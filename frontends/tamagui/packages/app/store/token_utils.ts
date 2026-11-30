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
