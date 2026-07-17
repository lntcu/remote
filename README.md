# Remote Lock

Remote Mac is a local-only iPhone and macOS helper pair. The iPhone app discovers the helper with Bonjour on your LAN, pairs with a six-digit code shown by the Mac app, and sends HMAC-signed commands. It can lock the Mac or turn the iPhone into a trackpad without a backend or App Store publishing.

## Run from Xcode

1. Open `remote.xcodeproj`.
2. Run the `MacLockHelper` scheme on the Mac you want to lock.
3. In the helper, click `Enable Accessibility`, then allow Mac Lock Helper in System Settings > Privacy & Security > Accessibility. This one-time permission lets it invoke the system Control-Command-Q lock shortcut.
4. Run the `RemotePhone` scheme on an iPhone connected to the same Wi-Fi network.
5. Accept the Local Network permission prompt on the phone.
6. Select the Mac and enter the six-digit code shown by the helper.
7. Tap `Lock Mac`, or open `Use as Trackpad` for pointer movement, tap-to-click, two-finger scrolling, and two-finger right-click.

Use `Unpair Mac` in the iPhone controls to remove a saved pairing. If the helper rejects an outdated credential, the iPhone automatically returns that Mac to the pairing-code flow so it can be paired again.

For a physical iPhone, select your development team in Xcode's Signing & Capabilities settings. The current project keeps deployment targets at `27.0` to match the requested iOS/macOS 27 setup; this machine has iOS/macOS SDK `26.5`, so local command-line validation may require lowering those targets or installing the iOS/macOS 27 SDK.

## Security model

The pairing code is only used to exchange a per-phone shared secret. Later lock and trackpad commands are signed with HMAC-SHA256 and rejected if the phone is not paired or the nonce was already used by the running helper.

This is intended for a trusted local network. It avoids a backend and avoids App Store distribution, but it is not a remote-over-internet solution.
