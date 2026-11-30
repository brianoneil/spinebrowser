# Passkeys

Passkeys don't work in Spine yet, and no code change will fix that. **Apple has to grant two managed entitlements first.** Until then WebKit tells every page there's no authenticator, and `navigator.credentials.create` and `get` fail with `NotAllowedError`.

To get passkeys working, follow the step-by-step [entitlements checklist](entitlements-checklist.md).

## What Apple gates

WKWebView only hands WebAuthn to apps Apple has approved as browsers. WebKit asks AuthenticationServices whether this app may reach passkeys, and AuthenticationServices checks the entitlement.

| Platform | Entitlement | Request form |
|---|---|---|
| iPhone, iPad | `com.apple.developer.web-browser` (Default Web Browser) | [default-browser-entitlement](https://developer.apple.com/contact/request/default-browser-entitlement/) |
| Mac | `com.apple.developer.web-browser.public-key-credential` (Web Browser Public Key Credential Requests, macOS 13.3+) | [macos-browsers-passkeys](https://developer.apple.com/contact/request/macos-browsers-passkeys/) |

The Account Holder on team 3YUUX4PHL7 has to file both forms. Associated Domains and `webcredentials` don't matter here. They're for apps signing in to their own domains, not browsers.

None of the current profiles carries either entitlement. Asking for one anyway stops the build:

```
error: Entitlement com.apple.developer.web-browser.public-key-credential requires approval from Apple to include in a profile.
error: Entitlement com.apple.developer.web-browser requires approval from Apple to include in a profile.
```

The Mac one even breaks ad-hoc local builds (`"Spine Mac" requires a provisioning profile`). That's why neither is switched on yet.

## Turning them on

Once Apple adds the capability to the App ID:

- **iOS.** In both Spinebrowser build configurations, change `"CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]"` to plain `CODE_SIGN_ENTITLEMENTS`. `Spinebrowser/Spinebrowser.entitlements` already holds the key.
- **Mac.** Add the key to `Mac/Spinebrowser-Mac.entitlements`:

  ```
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.web-browser.public-key-credential bool true" Mac/Spinebrowser-Mac.entitlements
  ```

  Local runs then need development signing (`-allowProvisioningUpdates`), not ad-hoc.

The Mac app already declares http and https in its Info.plist, one of Apple's criteria for the Mac entitlement. Nothing else changes in the app.

## Checking it

[webauthn.io](https://webauthn.io) is the quick test. Register, then sign in. From code, `PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()` flips from `false` to `true` once the entitlement is live.

## Sign-in windows

Plenty of sign-ins (Google, Apple, Microsoft, a lot of passkey sites) open a window with `window.open` and send the result back through `window.opener`. Spine now gives those windows a tab of their own that holds the page WebKit opened, so the opener link survives. When the window closes itself, its tab closes too. Links people click still follow the usual rules: a new tab, or a Glance off a pinned site.

`ASWebAuthenticationSession` doesn't help with passkeys inside a page. It runs a separate browser sheet for an app's own OAuth, so a site's WebAuthn call never reaches it.
