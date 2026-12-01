import { ClientError, Status } from 'nice-grpc-web';
import moment from 'moment';
import { describe, expect, test, vi } from 'vitest';
import { accessTokenDueForKeepAlive, accessTokenNeedsRefresh, isInvalidAccessTokenError, isUnauthenticatedError, refreshWithRetries, retryOnInvalidAccessToken } from './token_utils';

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

describe('accessTokenDueForKeepAlive', () => {
  const now = moment.utc('2026-01-01T12:00:00Z');

  test('a token with most of its life left is left alone', () => {
    expect(accessTokenDueForKeepAlive({ expiresAt: new Date('2026-01-01T12:15:00Z') }, now)).toBe(false);
  });

  test('a token that would run out before the next check is renewed now', () => {
    expect(accessTokenDueForKeepAlive({ expiresAt: new Date('2026-01-01T12:07:00Z') }, now)).toBe(true);
    expect(accessTokenDueForKeepAlive({ expiresAt: new Date('2026-01-01T11:59:00Z') }, now)).toBe(true);
  });

  test("a token that never expires, or an account's missing one, behaves as for a normal refresh", () => {
    expect(accessTokenDueForKeepAlive({}, now)).toBe(false);
    expect(accessTokenDueForKeepAlive(undefined, now)).toBe(true);
  });

  test("doesn't move the clock it is given", () => {
    const before = now.valueOf();
    accessTokenDueForKeepAlive({ expiresAt: new Date('2026-01-01T12:15:00Z') }, now);
    expect(now.valueOf()).toBe(before);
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

describe('refreshWithRetries', () => {
  const unavailable = () => new ClientError('/rellm.Rellm/AccessToken', Status.UNAVAILABLE, 'connection reset');
  const rejected = () => new ClientError('/rellm.Rellm/AccessToken', Status.UNAUTHENTICATED, 'not_authorized');
  const noSleep = async () => { };

  test('returns the result of the first attempt that works', async () => {
    const call = vi.fn().mockResolvedValue('tokens');
    expect(await refreshWithRetries(call, 3, () => 0, noSleep)).toEqual({ kind: 'ok', result: 'tokens' });
    expect(call).toHaveBeenCalledTimes(1);
  });

  test('retries a transient failure, waiting between attempts', async () => {
    const call = vi.fn().mockRejectedValueOnce(unavailable()).mockRejectedValueOnce(new Error('network down')).mockResolvedValue('tokens');
    const sleeps: number[] = [];
    const outcome = await refreshWithRetries(call, 3, (attempt) => attempt * 10, async (ms) => { sleeps.push(ms); });
    expect(outcome).toEqual({ kind: 'ok', result: 'tokens' });
    expect(call).toHaveBeenCalledTimes(3);
    expect(sleeps).toEqual([10, 20]);
  });

  test('gives up as "failed" (not "rejected") when every attempt fails transiently -- no reason to ask for a password', async () => {
    const call = vi.fn().mockRejectedValue(unavailable());
    const sleeps: number[] = [];
    expect(await refreshWithRetries(call, 3, () => 5, async (ms) => { sleeps.push(ms); })).toEqual({ kind: 'failed' });
    expect(call).toHaveBeenCalledTimes(3);
    expect(sleeps).toHaveLength(2); // no wait after the last attempt
  });

  test('a rejected refresh token is final: no retries, no waiting', async () => {
    const call = vi.fn().mockRejectedValue(rejected());
    const sleep = vi.fn();
    expect(await refreshWithRetries(call, 3, () => 5, sleep)).toEqual({ kind: 'rejected' });
    expect(call).toHaveBeenCalledTimes(1);
    expect(sleep).not.toHaveBeenCalled();
  });

  test('a rejection after a transient failure is still a rejection', async () => {
    const call = vi.fn().mockRejectedValueOnce(unavailable()).mockRejectedValue(rejected());
    expect(await refreshWithRetries(call, 3, () => 0, noSleep)).toEqual({ kind: 'rejected' });
    expect(call).toHaveBeenCalledTimes(2);
  });

  test('reports each failure', async () => {
    const seen: number[] = [];
    await refreshWithRetries(vi.fn().mockRejectedValue(unavailable()), 2, () => 0, noSleep, (_e, attempt) => seen.push(attempt));
    expect(seen).toEqual([1, 2]);
  });
});

describe('retryOnInvalidAccessToken', () => {
  const invalidAccessToken = () => new ClientError('/rellm.Rellm/GetCurrentUser', Status.UNAUTHENTICATED, 'invalid_auth_token');
  const unavailable = () => new ClientError('/rellm.Rellm/GetCurrentUser', Status.UNAVAILABLE, 'down');

  test('passes a working call straight through, without forcing a refresh', async () => {
    const attempt = vi.fn().mockResolvedValue('user');
    expect(await retryOnInvalidAccessToken(attempt)).toBe('user');
    expect(attempt.mock.calls).toEqual([[false]]);
  });

  test('on invalid_auth_token, tries once more with a forced refresh', async () => {
    const attempt = vi.fn().mockRejectedValueOnce(invalidAccessToken()).mockResolvedValue('user');
    expect(await retryOnInvalidAccessToken(attempt)).toBe('user');
    expect(attempt.mock.calls).toEqual([[false], [true]]);
  });

  test('gives up after that one retry, throwing what the server said', async () => {
    const attempt = vi.fn().mockRejectedValue(invalidAccessToken());
    await expect(retryOnInvalidAccessToken(attempt)).rejects.toBeInstanceOf(ClientError);
    expect(attempt).toHaveBeenCalledTimes(2);
  });

  test('other errors are not retried', async () => {
    const attempt = vi.fn().mockRejectedValue(unavailable());
    await expect(retryOnInvalidAccessToken(attempt)).rejects.toBeInstanceOf(ClientError);
    expect(attempt).toHaveBeenCalledTimes(1);
    const refused = vi.fn().mockRejectedValue(new ClientError('/x', Status.UNAUTHENTICATED, 'not_authorized'));
    await expect(retryOnInvalidAccessToken(refused)).rejects.toBeInstanceOf(ClientError);
    expect(refused).toHaveBeenCalledTimes(1);
  });
});
