import { ClientError, Status } from 'nice-grpc-web';
import moment from 'moment';

/** An access token this close to expiring (or past it) is traded for a new one before use. */
export const ACCESS_TOKEN_REFRESH_MARGIN_MINUTES = 2;

/**
 * Whether `token` has expired, or will within [ACCESS_TOKEN_REFRESH_MARGIN_MINUTES]. A token without an expiration
 * never expires.
 */
export function accessTokenNeedsRefresh(
  token: { expiresAt?: Date | string | undefined } | undefined,
  now: moment.Moment = moment.utc()
): boolean {
  if (!token) return true;
  if (!token.expiresAt) return false;
  return moment.utc(token.expiresAt).subtract(ACCESS_TOKEN_REFRESH_MARGIN_MINUTES, 'minutes').isBefore(now);
}

/** How often an idle app checks whether its access tokens are about to run out (see [accessTokenDueForKeepAlive]). */
export const ACCESS_TOKEN_KEEP_ALIVE_INTERVAL_MS = 5 * 60 * 1000;
/** An access token lives 15 minutes; one with less than this left at a check is renewed, so it never actually runs out. */
export const ACCESS_TOKEN_KEEP_ALIVE_LOOKAHEAD_MINUTES = 6;

/**
 * Whether an idle app should renew `token` now: it expires before the next check (plus the usual refresh margin). A token
 * embedded in a URL (media, avatars: `?authorization=`) is only as good as the stored one, and nothing else renews it while
 * no requests are being made.
 */
export function accessTokenDueForKeepAlive(
  token: { expiresAt?: Date | string | undefined } | undefined,
  now: moment.Moment = moment.utc()
): boolean {
  return accessTokenNeedsRefresh(token, now.clone().add(ACCESS_TOKEN_KEEP_ALIVE_LOOKAHEAD_MINUTES, 'minutes'));
}

/** The server refused the credentials it was given (a gRPC `UNAUTHENTICATED`), as opposed to being unreachable or failing. */
export function isUnauthenticatedError(e: unknown): boolean {
  return e instanceof ClientError && e.code === Status.UNAUTHENTICATED;
}

/**
 * The server doesn't (or no longer) accept the *access* token it was sent: expired, swept early, or minted from a
 * refresh token that has expired. A new access token fixes this; it says nothing about the refresh token. (A refresh
 * token the server rejects fails `AccessToken` itself with `not_authorized`.)
 */
export function isInvalidAccessTokenError(e: unknown): boolean {
  return isUnauthenticatedError(e) && (e as ClientError).details === 'invalid_auth_token';
}

/** How [refreshWithRetries] ended. */
export type RefreshOutcome<T> =
  | { kind: 'ok'; result: T }
  /** The server refused the refresh token itself: it's no good, and trying again won't change that. */
  | { kind: 'rejected' }
  /** Every attempt failed some other way (server unreachable, 5xx, ...): says nothing about the refresh token. */
  | { kind: 'failed' };

/**
 * Trades a refresh token for a new access token (`call`), trying again after a transient failure -- up to `maxAttempts`
 * times, waiting `delayMs(attempt)` in between -- but never after the server rejects the token (`UNAUTHENTICATED`).
 * Only a `rejected` outcome means the session is over.
 */
export async function refreshWithRetries<T>(
  call: () => Promise<T>,
  maxAttempts: number,
  delayMs: (failedAttempt: number) => number = (attempt) => 1000 * attempt,
  sleep: (ms: number) => Promise<void> = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
  onError: (e: unknown, attempt: number) => void = () => { }
): Promise<RefreshOutcome<T>> {
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      return { kind: 'ok', result: await call() };
    } catch (e) {
      onError(e, attempt);
      if (isUnauthenticatedError(e)) return { kind: 'rejected' };
      if (attempt < maxAttempts) await sleep(delayMs(attempt));
    }
  }
  return { kind: 'failed' };
}

/**
 * Runs `attempt(false)`; if the server says the access token it was given is no good (`invalid_auth_token`) -- which
 * a new access token fixes -- runs `attempt(true)` once more, told to get a fresh access token first. Any other error, or
 * the second failure, is thrown as is.
 */
export async function retryOnInvalidAccessToken<T>(attempt: (forceRefresh: boolean) => Promise<T>): Promise<T> {
  try {
    return await attempt(false);
  } catch (e) {
    if (!isInvalidAccessTokenError(e)) throw e;
    return await attempt(true);
  }
}
