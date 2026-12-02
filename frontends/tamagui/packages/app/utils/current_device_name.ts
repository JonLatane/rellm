import { Platform } from 'react-native';
import { tamaguiDeviceName } from './device_name';

/**
 * What this running app calls its session: sent as `deviceName` when logging in or creating an account, and again with every
 * `AccessToken` request, so the name follows the device (a browser or OS update) until the user renames the session themself.
 */
export const currentDeviceName = (): string =>
  tamaguiDeviceName({
    os: Platform.OS,
    version: Platform.Version,
    userAgent: typeof navigator !== 'undefined' ? navigator.userAgent : undefined,
  });
