# Passkey entitlements: the checklist

Passkeys stay off in Spine until Apple grants two entitlements. This page covers what to do from start to finish. The background lives in [passkeys.md](passkeys.md).

**You need:** the Account Holder login for team `3YUUX4PHL7`. Both apps use bundle ID `com.brainivy.spinebrowser`.

## 1. Request the iPhone and iPad entitlement

- [ ] Sign in as the Account Holder and open the [Default Web Browser entitlement request](https://developer.apple.com/contact/request/default-browser-entitlement/).
- [ ] App name **Spine**, bundle ID `com.brainivy.spinebrowser`.
- [ ] Submit. Apple asks for `com.apple.developer.web-browser`.

Apple checks the app against its browser rules: http and https are declared in Info.plist, the app opens to a page, search or bookmarks, and every page renders in WKWebView. Spine meets all three already.

## 2. Request the Mac entitlement

- [ ] Open the [macOS browser passkeys request](https://developer.apple.com/contact/request/macos-browsers-passkeys/).
- [ ] Same app name and bundle ID.
- [ ] Submit. Apple asks for `com.apple.developer.web-browser.public-key-credential` (Web Browser Public Key Credential Requests).

## 3. Wait for Apple's email

- [ ] Apple emails each approval separately, and they may arrive days apart.
- [ ] Confirm each one landed. In [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list), open the `com.brainivy.spinebrowser` identifier. Both capabilities show up there once granted.

Turn on only what Apple has granted. Switching one on early breaks every build of that app.

## 4. Turn on iOS (after the iPhone and iPad approval)

- [ ] Device builds sign with `Spinebrowser/Spinebrowser-Device.entitlements`, which holds iCloud and push for sync but not the browser key. Simulator builds sign with `Spinebrowser/Spinebrowser.entitlements`, which holds all three. Add the key to the device file:
  ```
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.web-browser bool true" Spinebrowser/Spinebrowser-Device.entitlements
  ```
  Once both files match, you can point both build configurations at one file and delete the other.
- [ ] Build for a device with `-allowProvisioningUpdates` so Xcode pulls a fresh profile.

## 5. Turn on Mac (after the Mac approval)

- [ ] Add the key:
  ```
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.web-browser.public-key-credential bool true" Mac/Spinebrowser-Mac.entitlements
  ```
- [ ] Local Mac runs already use development signing (`-allowProvisioningUpdates`), since sync's iCloud entitlement needs a provisioning profile too. Nothing changes there.

## 6. Check it works

- [ ] Open [webauthn.io](https://webauthn.io) in Spine. Register a passkey, then sign in with it.
- [ ] Try one real site too, such as Google or GitHub with a passkey.
- [ ] Do both on iPhone and on Mac.

If it still fails, run `PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()` in the page. `false` means the entitlement didn't reach the build, so check the profile from step 3.

## 7. Ship

- [ ] Commit the project and entitlements changes.
- [ ] Archive and upload to TestFlight for both apps, the same way as every other build.

## If a build fails

| Error | Meaning |
|---|---|
| `Entitlement … requires approval from Apple to include in a profile` | That entitlement isn't granted yet. Undo its step 4 or step 5. |
| `"Spine Mac" requires a provisioning profile` | The Mac key is on and the build is signed ad-hoc. Use `-allowProvisioningUpdates`. |
