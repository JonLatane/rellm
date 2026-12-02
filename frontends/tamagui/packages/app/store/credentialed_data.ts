import { AccessTokenResponse, ExpirableToken, User } from "@rellm/api";
import { useDebounceValue } from "@rellm/ui";
import { Metadata } from "nice-grpc-web";
import 'react-native-get-random-values';
import { RellmClientCreationArgs, accountID, accountsSlice, getServerClient, resetEvents, resetGroups, resetMedia, resetPosts, resetUsers, serverID } from ".";
import { store } from "./store";
import { currentDeviceName } from "../utils/current_device_name";
import { ACCESS_TOKEN_KEEP_ALIVE_INTERVAL_MS, accessTokenDueForKeepAlive, accessTokenNeedsRefresh, refreshWithRetries, retryOnInvalidAccessToken } from "./token_utils";
import { AccountOrServer, RellmAccount, RellmCredentialClient } from "./types";

const updatedTokenKey = (accountOrServer: AccountOrServer) => `${accountOrServer.account ? accountID(accountOrServer.account) : ""}@${accountOrServer.server ? serverID(accountOrServer.server) : ""}`;
const updatedAccessTokens = new Map<string, { accessToken: ExpirableToken, refreshToken: ExpirableToken | undefined }>();
export function resetAccessTokens() {
  updatedAccessTokens.clear();
}

/**
 * Saves `updated` -- a refreshed copy of `original` -- unless, in the meantime, the user removed the account or signed in to it
 * again (a different refresh token): either way what this refresh learned is stale, and `upsertAccount` would bring a removed
 * account (and its tokens) back.
 */
function upsertIfStillSignedIn(original: RellmAccount, updated: RellmAccount) {
  const id = accountID(original);
  const current = id ? store.getState().accounts.entities[id] : undefined;
  if (!current || current.refreshToken.token !== original.refreshToken.token) return;
  store.dispatch(accountsSlice.actions.upsertAccount(updated));
}

/** How many times a transient failure (server unreachable, 5xx, ...) of `AccessToken` is tried before giving up for now. */
const ACCESS_TOKEN_MAX_ATTEMPTS = 3;

/**
 * A client for `accountOrServer`, with a valid access token in its `credential` when there's an account.
 *
 * If the access token needs replacing (or `forceRefresh` says the server has just refused it), the account's refresh
 * token is traded for a new one. When that *fails*, the account is only flagged `needsReauthentication` if the server
 * actually rejected the refresh token (`UNAUTHENTICATED`) -- a network blip or a server error is retried and, if it
 * persists, leaves the client without a `credential` (so the call fails, and the next one tries again) rather than
 * making the user type their password in again.
 */
export async function getCredentialClient(accountOrServer: AccountOrServer, args?: RellmClientCreationArgs, forceRefresh: boolean = false): Promise<RellmCredentialClient> {
  const { account: account, server } = accountOrServer;
  const client = await getServerClient(server!, args);
  if (!account) {
    return client;
  } else {
    let updatedAccount: RellmAccount = { ...account };
    const metadata = Metadata();
    const key = updatedTokenKey(accountOrServer);

    if (forceRefresh || accessTokenNeedsRefresh(account.accessToken)) {
      if (forceRefresh) updatedAccessTokens.delete(key);
      let updatedAccessToken: ExpirableToken | undefined = updatedAccessTokens.get(key)?.accessToken;
      if (updatedAccessToken && accessTokenNeedsRefresh(updatedAccessToken)) {
        // The token cached by an earlier refresh has itself run out; don't hand it out again.
        updatedAccessTokens.delete(key);
        updatedAccessToken = undefined;
      }
      if (updatedAccessToken) {
        metadata.append('authorization', updatedAccessToken.token);
      } else {
        const outcome = await refreshWithRetries(
          () => client.accessToken({ refreshToken: account.refreshToken.token, deviceName: currentDeviceName() }),
          ACCESS_TOKEN_MAX_ATTEMPTS,
          (failedAttempt) => 1000 * failedAttempt,
          undefined,
          (error, attempt) => console.log("failed to load access token with refresh token ", { error, tokenKey: key, attempt })
        );

        if (outcome.kind !== 'ok') {
          if (outcome.kind === 'rejected') {
            // The server refused the refresh token itself; this account has to sign in again.
            setTimeout(() => {
              updatedAccount = { ...account, lastSyncFailed: true, needsReauthentication: true };
              upsertIfStillSignedIn(account, updatedAccount);
            }, 1000);
          }
          return client;
        }
        const accessTokenResult: AccessTokenResponse = outcome.result;
        updatedAccount = {
          ...account,
          accessToken: accessTokenResult.accessToken ?? account.accessToken,
          refreshToken: accessTokenResult.refreshToken ?? account.refreshToken,
          lastSyncFailed: false,
          needsReauthentication: false
        };

        updatedAccessTokens.set(key, { accessToken: accessTokenResult.accessToken!, refreshToken: accessTokenResult.refreshToken });
        metadata.append('authorization', accessTokenResult.accessToken!.token);

        setTimeout(() => {
          upsertIfStillSignedIn(account, updatedAccount);
        }, 1000);
      }
    } else {
      metadata.append('authorization', account.accessToken.token);
    }

    return { ...client, credential: { metadata } };
  }
}

/**
 * Ends `account`'s session on its server (`DeleteRefreshToken`: this session) as it is signed out here, so a copy of its
 * tokens -- a browser profile on a shared computer, say -- stops working instead of living on forever (refresh tokens
 * don't expire by default). Best effort: call it *before* removing the account, don't wait for it; an account that needs
 * to sign in again anyway, or whose server can't be reached, simply has nothing to end.
 */
export async function signOutOnServer(account: RellmAccount): Promise<void> {
  if (account.needsReauthentication) return;
  try {
    const client = await getCredentialClient({ account, server: account.server });
    if (!client.credential) return;
    await client.deleteRefreshToken({}, client.credential);
  } catch (e) {
    console.log('could not end the session on the server', e);
  }
}

/**
 * Keeps signed-in accounts' access tokens fresh while the app sits open and idle: requests renew a token on demand, but one
 * embedded in a URL (see use_media_url) is only as good as the stored one. Returns a function that stops it.
 */
export function startKeepingAccessTokensFresh(): () => void {
  const tick = () => {
    for (const account of Object.values(store.getState().accounts.entities)) {
      if (!account || account.needsReauthentication || !accessTokenDueForKeepAlive(account.accessToken)) continue;
      // Forced: the token isn't within getCredentialClient's own (shorter) refresh margin yet. It stores the result; a
      // failure is retried at the next tick.
      getCredentialClient({ account, server: account.server }, undefined, true).catch((e) => console.log('keeping the access token fresh failed', e));
    }
  };
  const handle = setInterval(tick, ACCESS_TOKEN_KEEP_ALIVE_INTERVAL_MS);
  return () => clearInterval(handle);
}

/**
 * The account's `User`, as `GetCurrentUser` sees it -- the check that an account's tokens still work. If the server
 * says the access token is no good (`invalid_auth_token`) it is replaced using the refresh token and the call is tried
 * once more. Throws what the server threw; callers should only treat [isUnauthenticatedError] as "sign in again" (an
 * unreachable server isn't a reason to).
 */
export async function loadAccountUser(account: RellmAccount): Promise<User> {
  const accountOrServer = { account, server: account.server };
  return retryOnInvalidAccessToken(async (forceRefresh) => {
    const client = await getCredentialClient(accountOrServer, undefined, forceRefresh);
    if (!client.credential) {
      // Couldn't get an access token (see getCredentialClient); calling without one would only come back UNAUTHENTICATED.
      throw new Error(`Couldn't get an access token for ${accountID(account)}; the server may be unreachable.`);
    }
    return client.getCurrentUser({}, client.credential);
  });
}

// Reset store data that depends on selected server/account. Debounced.
export function resetCredentialedData(serverHost: string | undefined) {
  if (pendingServerHostResets.has(serverHost)) return;
  if (!serverHost) return;

  pendingServerHostResets.add(serverHost);
  setTimeout(() => {
    console.log('resetting credentialed data for', serverHost)
    pendingServerHostResets.delete(serverHost);

    store.dispatch(resetMedia({ serverHost }));
    store.dispatch(resetEvents({ serverHost }));
    store.dispatch(resetPosts({ serverHost }));
    store.dispatch(resetGroups({ serverHost }));
    store.dispatch(resetUsers({ serverHost }));
  }, 1000);
}
const pendingServerHostResets = new Set<string | undefined>();

// To be used when resetting data that depends on the selected server/account.
export function useDebouncedAccountOrServer(accountOrServer: AccountOrServer): { serverId: string | undefined, accountId: string | undefined } {
  const { server, account } = accountOrServer;
  return useDebounceValue({
    serverId: server ? serverID(server) : undefined,
    accountId: account ? accountID(account) : undefined
  }, 3000);
}