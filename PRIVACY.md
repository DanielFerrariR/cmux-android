# Shannon privacy policy

_Last updated: December 6, 2026_

Shannon is an Android app that connects your phone to cmux on your own Mac. This policy explains what it does with your data. In short: Shannon has no servers, no accounts, no analytics and no ads, and the developer receives none of your data.

## What Shannon handles, and where it goes

- **Your Mac's address and token.** When you pair Shannon with your Mac (by scanning the QR code or pasting the setup link), it stores the Mac's tailnet address and the bridge's access token on your phone, in Android's encrypted storage, with a copy in the app's private storage for the notification service. They're used only to connect to your Mac.
- **What you see and type.** Terminal output, Claude Code conversations, markdown files, browser tab frames, notifications, and anything you type travel only between your phone and the bridge running on your Mac, over your Tailscale network. Shannon doesn't send them anywhere else.
- **Settings.** Preferences such as the last tab you opened are stored on your phone.
- **Notifications.** Shannon keeps a connection to your Mac in a foreground service so cmux notifications reach your phone. They come straight from your Mac over Tailscale. No push service (such as Firebase Cloud Messaging) is involved.
- **Camera.** The camera is used only to scan the pairing QR code that the bridge's installer shows on your Mac. Images are processed on the phone and aren't stored or uploaded.
- **Links.** If you open a link or a browser page on the phone, it opens in your phone's browser, under that browser's own privacy policy.

## Third parties

Shannon itself doesn't collect, sell or share personal data.

The QR scanner uses Google's ML Kit, which runs on the phone. Google may collect limited diagnostic and usage information from ML Kit (such as device and app information and performance metrics) to maintain and improve it. Google's privacy policy covers that: https://policies.google.com/privacy

Your connection relies on Tailscale, which you install and sign in to separately. It is covered by Tailscale's own privacy policy.

Google Play handles purchases under Google's terms. The developer only receives the usual anonymous sales and install statistics from Google Play.

## Deleting your data

Everything Shannon stores is on your phone. "Disconnect & forget this Mac" in Settings removes the pairing. Uninstalling the app removes everything else. On the Mac, `bridge/install.sh --uninstall` removes the bridge.

## Children

Shannon is a developer tool and isn't directed at children.

## Changes

Any changes to this policy will be published at this address, with a new date above.

## Contact

Questions about this policy: open an issue at https://github.com/DanielFerrariR/shannon/issues
