import { ConfidentialClientApplication, InteractionRequiredAuthError } from 'npm:@azure/msal-node@7.2.4';
import { MAILBOX_SCOPES, MailboxError, type MicrosoftClient } from './mailbox-service.ts';
export function microsoftClient({
  clientId,
  clientSecret,
  redirectUri,
}: {
  clientId: string;
  clientSecret: string;
  redirectUri: string;
}): MicrosoftClient {
  const app = new ConfidentialClientApplication({
    auth: { clientId, clientSecret, authority: 'https://login.microsoftonline.com/common' },
    system: {
      loggerOptions: { piiLoggingEnabled: false, loggerCallback: () => {} },
      networkClient: {
        async sendGetRequestAsync<T>(url: string, options?: { headers?: Record<string, string> }) {
          const response = await fetch(url, { headers: options?.headers, signal: AbortSignal.timeout(15000) });
          return {
            headers: Object.fromEntries(response.headers),
            status: response.status,
            body: (await response.json()) as T,
          };
        },
        async sendPostRequestAsync<T>(url: string, options?: { headers?: Record<string, string>; body?: string }) {
          const response = await fetch(url, {
            method: 'POST',
            headers: options?.headers,
            body: options?.body,
            signal: AbortSignal.timeout(15000),
          });
          return {
            headers: Object.fromEntries(response.headers),
            status: response.status,
            body: (await response.json()) as T,
          };
        },
      },
    },
  });
  return {
    authorize: (state, challenge) =>
      app.getAuthCodeUrl({
        scopes: [...MAILBOX_SCOPES, 'offline_access'],
        redirectUri,
        state,
        codeChallenge: challenge,
        codeChallengeMethod: 'S256',
        prompt: 'select_account',
      }),
    async redeem(code, verifier) {
      const token = await app.acquireTokenByCode({
        code,
        codeVerifier: verifier,
        scopes: [...MAILBOX_SCOPES, 'offline_access'],
        redirectUri,
      });
      if (!token?.account || !token.accessToken) throw new MailboxError('connection_failed');
      return {
        accountId: token.account.homeAccountId,
        accessToken: token.accessToken,
        scopes: token.scopes,
        cache: app.getTokenCache().serialize(),
      };
    },
    async refresh(cache, accountId) {
      app.getTokenCache().deserialize(cache);
      const account = await app.getTokenCache().getAccountByHomeId(accountId);
      if (!account) throw new MailboxError('reconnect_required', 409);
      try {
        const token = await app.acquireTokenSilent({ account, scopes: MAILBOX_SCOPES });
        if (!token?.accessToken) throw new MailboxError('reconnect_required', 409);
        return { accessToken: token.accessToken, cache: app.getTokenCache().serialize() };
      } catch (error) {
        if (
          error instanceof InteractionRequiredAuthError ||
          (error && typeof error === 'object' && 'errorCode' in error && error.errorCode === 'invalid_grant')
        )
          throw new MailboxError('reconnect_required', 409);
        throw error;
      }
    },
  };
}
