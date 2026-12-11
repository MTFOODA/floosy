# Install a personal iPhone test build from Windows

## SMS support

Floosy's direct SMS inbox reader is Android-only. The **Import Bank SMS** action requires iOS 16+, while unattended Message automation requires iOS 17+. It queues explicitly supplied bank messages locally; Floosy processes them with its existing SMS parser when you open the app. One IPA targets iPhone 15 through iPhone 18 families, with setup instructions selected by installed iOS. See the [setup and testing guide](ios-bank-messages.md) or [Arabic instructions](ios-bank-messages-ar.md).

This does not grant access to historical SMS or provide unrestricted background financial processing. Apple's message-filter extensions do not provide the Android inbox-reading API. See [Apple's message filtering documentation](https://developer.apple.com/documentation/identitylookup/sms-and-mms-message-filtering).

## Download the Sideloadly IPA from GitHub

1. Open the repository's **Actions → iPhone IPA for Sideloadly** workflow.
2. Select a successful run for the desired commit, or use **Run workflow** on main.
3. Download **floosy-iphone-sideloadly** from its artifacts and extract the ZIP.
4. Use **floosy-iphone-unsigned.ipa** in Sideloadly. This is a physical-device arm64 release, packaged without signing; Sideloadly signs it using the tester's Apple account.
5. The bundle also includes its SHA-256 checksum, source commit and bank-message setup instructions. GitHub artifact downloads require login and are retained for 14 days.

The GitHub workflow checks the native message filter and builds on macOS using the same Flutter version as the local test suite. No Apple ID, signing certificate or server AI secret is required in GitHub for this unsigned build.

## Alternative: build the device IPA in Codemagic

1. Push the current project, including `codemagic.yaml`, to the repository connected to Codemagic.
2. Refresh the branch configuration in Codemagic.
3. Start a build using **Floosy iPhone - Sign on Windows** (`ios-device-unsigned`).
4. Download **floosy-iphone-unsigned.ipa** from the successful build's artifacts.

This workflow builds for a physical iPhone in release mode. The IPA is unsigned and needs local signing before installation. The simulator ZIP produced by the other workflow cannot be installed on an iPhone.

## Sign and install using Sideloadly

1. Download the Windows version from [Sideloadly's official site](https://sideloadly.io/) and follow its Apple component requirements.
2. Connect the unlocked iPhone using a USB cable and accept **Trust This Computer**.
3. Open Sideloadly, select the iPhone, and load `floosy-iphone-unsigned.ipa`.
4. Enter your Apple ID directly in Sideloadly and complete its signing and installation prompts. These credentials are not needed by this repository or Codemagic.
5. On iPhone, trust the developer under **Settings > General > VPN & Device Management**.
6. Enable **Settings > Privacy & Security > Developer Mode**, if required, and follow the restart prompts.
7. Open Floosy.

Sideloadly supports free Apple IDs. Free-account signatures last seven days and need refreshing; the free account also has a three-app limit. See [Sideloadly's FAQ](https://sideloadly.io/faq).

For TestFlight distribution, use an Apple Developer Program membership and a separately configured signing and App Store Connect workflow. See [Codemagic's signing guide](https://docs.codemagic.io/yaml-code-signing/signing-ios/).
