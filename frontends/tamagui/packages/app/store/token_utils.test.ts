import { ClientError, Status } from 'nice-grpc-web';
import moment from 'moment';
import { describe, expect, test } from 'vitest';
import { accessTokenNeedsRefresh, isInvalidAccessTokenError, isUnauthenticatedError } from './token_utils';

describe('accessTokenNeedsRefresh', () => {
  const now = moment.utc('2026-01-01T12:00:00Z');

  test('a token with plenty of life left is used as is', () => {
    expect(accessTokenNeedsRefresh({ expiresAt: new Date('2026-01-01T12:15:00Z') }, now)).toBe(false);
  });

  test('a token about to expire is refreshed first', () => {
    expect(accessTokenNeedsRefresh({ expiresAt: new Date('2026-01-01T12:01:00Z') }, now)).toBe(true);
  });

  test('an expired token is refreshed', () => {
    expect(accessTokenNeedsRefresh({ expiresAt: new Date('2026-01-01T11:00:00Z') }, now)).toBe(true);
  });

  test('a token with no expiration never needs it; no token at all does', () => {
    expect(accessTokenNeedsRefresh({}, now)).toBe(false);
    expect(accessTokenNeedsRefresh(undefined, now)).toBe(true);
  });
});

describe('error classification', () => {
  const invalidAccessToken = new ClientError('/rellm.Rellm/GetCurrentUser', Status.UNAUTHENTICATED, 'invalid_auth_token');
  const refreshRejected = new ClientError('/rellm.Rellm/AccessToken', Status.UNAUTHENTICATED, 'not_authorized');
  const unavailable = new ClientError('/rellm.Rellm/AccessToken', Status.UNAVAILABLE, 'connection reset');

  test('only UNAUTHENTICATED means the credentials were refused', () => {
    expect(isUnauthenticatedError(invalidAccessToken)).toBe(true);
    expect(isUnauthenticatedError(refreshRejected)).toBe(true);
    expect(isUnauthenticatedError(unavailable)).toBe(false);
    expect(isUnauthenticatedError(new Error('network down'))).toBe(false);
    expect(isUnauthenticatedError(undefined)).toBe(false);
  });

  test('only invalid_auth_token is worth a refresh-and-retry', () => {
    expect(isInvalidAccessTokenError(invalidAccessToken)).toBe(true);
    expect(isInvalidAccessTokenError(refreshRejected)).toBe(false);
    expect(isInvalidAccessTokenError(unavailable)).toBe(false);
  });
});
