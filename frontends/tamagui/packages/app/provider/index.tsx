import { CustomToast, TamaguiProvider, TamaguiProviderProps, ToastProvider } from '@rellm/ui';
import { persistor, store } from "app/store";
// Imported from its own module, not through the `app/store` index: one more named export pulled through the index reorders the
// store's cyclic module graph (index -> store -> modules -> accounts_state -> index) and breaks the production build with
// "Cannot access 'accountsReducer' before initialization".
import { startKeepingAccessTokensFresh } from "app/store/credentialed_data";
import { useEffect } from 'react';
import { Provider as ReduxProvider } from "react-redux";
import { PersistGate } from 'redux-persist/integration/react';
import config from '../tamagui.config';


/** Renders nothing; keeps signed-in accounts' access tokens from running out while the app sits idle. */
function AccessTokenKeepAlive() {
  useEffect(() => startKeepingAccessTokensFresh(), []);
  return null;
}

export function Provider({ children, ...rest }: Omit<TamaguiProviderProps, 'config'>) {
  // When/if redux-persist is updated to support React 18, this shim can be removed.
  const PersistGateShim = PersistGate as any;
  return (
    <ReduxProvider store={store}>
      <PersistGateShim loading={null} persistor={persistor}>
        <TamaguiProvider
          config={config}
          disableInjectCSS
          {...rest}
        >
          <ToastProvider
            swipeDirection="horizontal"
            duration={6000}
            native={
              [
                /* uncomment the next line to do native toasts on mobile. NOTE: it'll require you making a dev build and won't work with Expo Go */
                // 'mobile'
              ]
            }
          >
            <AccessTokenKeepAlive />
            {children}

            <CustomToast />
            {/* <ToastViewport multipleToasts flexDirection="column" bottom={75} right={5} /> */}
          </ToastProvider>
          {/* <NavigationProvider>{children}</NavigationProvider> */}
        </TamaguiProvider>
      </PersistGateShim>
    </ReduxProvider>
  )
}
