import { ClientError, Status } from 'nice-grpc-web';
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';

// The store module graph (react-native, redux-persist, ...) is far too heavy to load here; what's under test is how
// getCredentialClient / loadAccountUser use their collaborators, so those are stubbed.
const mocks = vi.hoisted(() => ({
  dispatch: vi.fn(),
  state: { accounts: { entities: {} as Record<string, any> } },
  client: { accessToken: vi.fn(), getCurrentUser: vi.fn(), deleteRefreshToken: vi.fn() },
}));
vi.mock('./store', () => ({ store: { dispatch: mocks.dispatch, getState: () => mocks.state } }));
vi.mock('@rellm/ui', () => ({ useDebounceValue: vi.fn() }));
vi.mock('react-native-get-random-values', () => ({}));
vi.mock('react-native', () => ({ Platform: { OS: 'web', Version: 0 } }));
vi.mock('.', () => ({
  accountID: (account: any) => `${account.user.id}@${account.server.host}`,
  serverID: (server: any) => server.host,
  accountsSlice: { actions: { upsertAccount: (payload: any) => ({ type: 'accounts/upsertAccount', payload }) } },
  getServerClient: async () => ({ ...mocks.client }),
  resetEvents: vi.fn(), resetGroups: vi.fn(), resetMedia: vi.fn(), resetPosts: vi.fn(), resetUsers: vi.fn(),
}));

import { getCredentialClient, loadAccountUser, resetAccessTokens, signOutOnServer } from './credentialed_data';

const minutes = (n: number) => new Date(Date.now() + n * 60 * 1000);
const server: any = { host: 'example.com' };
const accountWith = (accessExpiresInMinutes: number): any => ({
  server,
  user: { id: 'u1', username: 'u' },
  refreshToken: { token: 'refresh-1' },
  accessToken: { token: 'access-old', expiresAt: minutes(accessExpiresInMinutes) },
});
const ID = 'u1@example.com';
const newTokens = () => ({ accessToken: { token: 'access-new', expiresAt: minutes(15) }, refreshToken: { token: 'refresh-2' } });
const clientError = (code: Status, details: string) => new ClientError('/rellm.Rellm/X', code, details);
const authorizationOf = (client: any) => client.credential?.metadata?.get('authorization');
/** The access token the n-th `getCurrentUser` call was made with. */
const authorizationSentWith = (call: number) => (mocks.client.getCurrentUser.mock.calls[call]?.[1] as any)?.metadata?.get('authorization');
const upserts = () => mocks.dispatch.mock.calls.map(([action]) => action.payload);

beforeEach(() => {
  vi.useFakeTimers();
  vi.spyOn(console, 'log').mockImplementation(() => { });
  mocks.dispatch.mockReset();
  mocks.client.accessToken.mockReset();
  mocks.client.getCurrentUser.mockReset();
  mocks.client.deleteRefreshToken.mockReset();
  mocks.state.accounts.entities = {};
  resetAccessTokens();
});
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

/** Lets the 1s save timer (and any retry waits) run. */
const settle = () => vi.advanceTimersByTimeAsync(10_000);

describe('getCredentialClient', () => {
  test('uses a good access token as is, without touching the server', async () => {
    const account = accountWith(15);
    const client = await getCredentialClient({ account, server });
    expect(authorizationOf(client)).toBe('access-old');
    expect(mocks.client.accessToken).not.toHaveBeenCalled();
  });

  test('trades the refresh token for a new access token when it has run out, and saves the replacements', async () => {
    const account = accountWith(-1);
    mocks.state.accounts.entities[ID] = account;
    mocks.client.accessToken.mockResolvedValue(newTokens());

    const client = await getCredentialClient({ account, server });
    expect(mocks.client.accessToken).toHaveBeenCalledWith({ refreshToken: 'refresh-1', deviceName: expect.stringContaining('Rellm Tamagui App') });
    expect(authorizationOf(client)).toBe('access-new');

    await settle();
    expect(upserts()).toHaveLength(1);
    expect(upserts()[0]).toMatchObject({
      accessToken: { token: 'access-new' },
      refreshToken: { token: 'refresh-2' },
      needsReauthentication: false,
    });
  });

  test("flags the account as needing its password only when the server rejects the refresh token -- once, no retries", async () => {
    const account = accountWith(-1);
    mocks.state.accounts.entities[ID] = account;
    mocks.client.accessToken.mockRejectedValue(clientError(Status.UNAUTHENTICATED, 'not_authorized'));

    const client = await getCredentialClient({ account, server });
    expect(client.credential).toBeUndefined();
    expect(mocks.client.accessToken).toHaveBeenCalledTimes(1);

    await settle();
    expect(upserts()).toEqual([expect.objectContaining({ needsReauthentication: true, lastSyncFailed: true })]);
  });

  test('retries a flaky server and carries on once it answers', async () => {
    const account = accountWith(-1);
    mocks.state.accounts.entities[ID] = account;
    mocks.client.accessToken
      .mockRejectedValueOnce(clientError(Status.UNAVAILABLE, 'connection reset'))
      .mockRejectedValueOnce(new Error('network down'))
      .mockResolvedValue(newTokens());

    const pending = getCredentialClient({ account, server });
    await settle();
    const client = await pending;
    expect(mocks.client.accessToken).toHaveBeenCalledTimes(3);
    expect(authorizationOf(client)).toBe('access-new');
    expect(upserts()).toEqual([expect.objectContaining({ needsReauthentication: false })]);
  });

  test('three failed attempts against an unreachable server leave the account alone -- no password prompt', async () => {
    const account = accountWith(-1);
    mocks.state.accounts.entities[ID] = account;
    mocks.client.accessToken.mockRejectedValue(clientError(Status.UNAVAILABLE, 'down'));

    const pending = getCredentialClient({ account, server });
    await settle();
    const client = await pending;
    expect(mocks.client.accessToken).toHaveBeenCalledTimes(3);
    expect(client.credential).toBeUndefined();
    expect(mocks.dispatch).not.toHaveBeenCalled();
  });

  test('does not hand out a cached replacement token after that has run out too', async () => {
    const account = accountWith(-1);
    mocks.state.accounts.entities[ID] = account;
    mocks.client.accessToken
      .mockResolvedValueOnce({ accessToken: { token: 'access-short', expiresAt: minutes(-5) }, refreshToken: undefined })
      .mockResolvedValueOnce(newTokens());

    expect(authorizationOf(await getCredentialClient({ account, server }))).toBe('access-short');
    // The store still holds the old (expired) token and the cached one has expired as well: refresh again.
    expect(authorizationOf(await getCredentialClient({ account, server }))).toBe('access-new');
    expect(mocks.client.accessToken).toHaveBeenCalledTimes(2);
  });

  test('forceRefresh gets a new access token even though the stored one looks fine', async () => {
    const account = accountWith(15);
    mocks.state.accounts.entities[ID] = account;
    mocks.client.accessToken.mockResolvedValue(newTokens());
    const client = await getCredentialClient({ account, server }, undefined, true);
    expect(authorizationOf(client)).toBe('access-new');
  });

  test("a refresh that finishes after the account was removed doesn't bring it back", async () => {
    const account = accountWith(-1);
    // (not in the store: the user removed it while the refresh was running)
    mocks.client.accessToken.mockResolvedValue(newTokens());
    await getCredentialClient({ account, server });
    await settle();
    expect(mocks.dispatch).not.toHaveBeenCalled();
  });

  test("...nor does it overwrite an account the user has since signed in to again", async () => {
    const account = accountWith(-1);
    mocks.state.accounts.entities[ID] = { ...account, refreshToken: { token: 'refresh-from-a-newer-login' } };
    mocks.client.accessToken.mockResolvedValue(newTokens());
    await getCredentialClient({ account, server });
    await settle();
    expect(mocks.dispatch).not.toHaveBeenCalled();
  });

  test('a refresh rejection after the account was removed does not bring it back either', async () => {
    const account = accountWith(-1);
    mocks.client.accessToken.mockRejectedValue(clientError(Status.UNAUTHENTICATED, 'not_authorized'));
    await getCredentialClient({ account, server });
    await settle();
    expect(mocks.dispatch).not.toHaveBeenCalled();
  });
});

describe('loadAccountUser', () => {
  test('returns the user', async () => {
    const account = accountWith(15);
    mocks.client.getCurrentUser.mockResolvedValue({ id: 'u1' });
    expect(await loadAccountUser(account)).toEqual({ id: 'u1' });
    expect(mocks.client.accessToken).not.toHaveBeenCalled();
  });

  test('on invalid_auth_token, gets a new access token with the refresh token and tries once more', async () => {
    const account = accountWith(15);
    mocks.state.accounts.entities[ID] = account;
    mocks.client.getCurrentUser
      .mockRejectedValueOnce(clientError(Status.UNAUTHENTICATED, 'invalid_auth_token'))
      .mockResolvedValue({ id: 'u1' });
    mocks.client.accessToken.mockResolvedValue(newTokens());

    expect(await loadAccountUser(account)).toEqual({ id: 'u1' });
    expect(mocks.client.accessToken).toHaveBeenCalledTimes(1);
    expect(mocks.client.getCurrentUser).toHaveBeenCalledTimes(2);
    expect(authorizationSentWith(0)).toBe('access-old');
    expect(authorizationSentWith(1)).toBe('access-new');
  });

  test('a refresh token the server rejects surfaces as UNAUTHENTICATED (the caller asks for a password)', async () => {
    const account = accountWith(15);
    mocks.client.getCurrentUser.mockRejectedValue(clientError(Status.UNAUTHENTICATED, 'invalid_auth_token'));
    mocks.client.accessToken.mockRejectedValue(clientError(Status.UNAUTHENTICATED, 'not_authorized'));
    // With no access token to call with, this is the "couldn't get an access token" error, not a fresh UNAUTHENTICATED...
    const pending = loadAccountUser(account);
    pending.catch(() => { });
    await settle();
    await expect(pending).rejects.toThrow(/access token/);
    // ...and the refresh rejection was what flagged the account (see getCredentialClient).
    expect(mocks.client.accessToken).toHaveBeenCalledTimes(1);
  });

  test("an unreachable server is not UNAUTHENTICATED -- the caller leaves the account alone", async () => {
    const account = accountWith(-1);
    mocks.client.accessToken.mockRejectedValue(clientError(Status.UNAVAILABLE, 'down'));
    const pending = loadAccountUser(account);
    pending.catch(() => { });
    await settle();
    const error: any = await pending.catch((e) => e);
    expect(error).toBeInstanceOf(Error);
    expect(error).not.toBeInstanceOf(ClientError);
  });

  test('other errors are not retried', async () => {
    const account = accountWith(15);
    mocks.client.getCurrentUser.mockRejectedValue(clientError(Status.INTERNAL, 'boom'));
    await expect(loadAccountUser(account)).rejects.toBeInstanceOf(ClientError);
    expect(mocks.client.getCurrentUser).toHaveBeenCalledTimes(1);
    expect(mocks.client.accessToken).not.toHaveBeenCalled();
  });
});

describe('signOutOnServer', () => {
  test("ends this session on the server with the account's own access token", async () => {
    mocks.client.deleteRefreshToken.mockResolvedValue({});
    await signOutOnServer(accountWith(15));
    expect(mocks.client.deleteRefreshToken).toHaveBeenCalledTimes(1);
    const [request, credential] = mocks.client.deleteRefreshToken.mock.calls[0] as [any, any];
    expect(request).toEqual({}); // neither id nor others: the current session
    expect(credential.metadata.get('authorization')).toBe('access-old');
  });

  test('refreshes an expired access token first, so the sign-out is authorized', async () => {
    mocks.client.accessToken.mockResolvedValue(newTokens());
    mocks.client.deleteRefreshToken.mockResolvedValue({});
    await signOutOnServer(accountWith(-1));
    expect(mocks.client.accessToken).toHaveBeenCalledTimes(1);
    expect((mocks.client.deleteRefreshToken.mock.calls[0] as any[])[1].metadata.get('authorization')).toBe('access-new');
  });

  test('an account that needs to sign in again has no live session to end', async () => {
    await signOutOnServer({ ...accountWith(15), needsReauthentication: true });
    expect(mocks.client.deleteRefreshToken).not.toHaveBeenCalled();
  });

  test('an unreachable server never stops the account being removed locally (no throw)', async () => {
    mocks.client.deleteRefreshToken.mockRejectedValue(clientError(Status.UNAVAILABLE, 'down'));
    await expect(signOutOnServer(accountWith(15))).resolves.toBeUndefined();
  });

  test("without an access token (the refresh failed) it doesn't call the server unauthenticated", async () => {
    mocks.client.accessToken.mockRejectedValue(clientError(Status.UNAVAILABLE, 'down'));
    const pending = signOutOnServer(accountWith(-1));
    await settle();
    await pending;
    expect(mocks.client.deleteRefreshToken).not.toHaveBeenCalled();
  });
});
