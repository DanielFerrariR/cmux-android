# Shannon privacy policy

_Last updated: December 6, 2026 (attachments)_

Shannon is an Android app that connects your phone to cmux on your own Mac. This policy explains what it does with your data. In short: Shannon has no servers, no accounts, no analytics and no ads, and the developer receives none of your data.

## What Shannon handles, and where it goes

- **Your Mac's address and token.** When you pair Shannon with your Mac (by scanning the QR code or pasting the setup link), it stores the Mac's tailnet address and the bridge's access token on your phone, in Android's encrypted storage, with a copy in the app's private storage for the notification service. They're used only to connect to your Mac.
- **What you see and type.** Terminal output, Claude Code conversations, markdown files, browser tab frames, notifications, and anything you type travel only between your phone and the bridge running on your Mac, over your Tailscale network. Shannon doesn't send them anywhere else.
- **Settings.** Preferences such as the last tab you opened are stored on your phone.
- **Notifications.** Shannon keeps a connection to your Mac in a foreground service so cmux notifications reach your phone. They come straight from your Mac over Tailscale. No push service (such as Firebase Cloud Messaging) is involved.
- **Photos and files you attach.** When you attach a photo or file to a message, Shannon sends it only to the bridge on your Mac, over Tailscale. The bridge keeps it in `~/.local/share/shannon/uploads` on your Mac and deletes it after 30 days, or right away if you remove it from the message before sending. Shannon only sees the photos and files you pick, through Android's own pickers.
- **Camera.** The camera is used to scan the pairing QR code, and to take a photo when you choose "Take a photo" to attach one. A QR scan is processed on the phone and isn't stored or uploaded. A photo you take goes only to your Mac, as above.
- **Your project's file names.** When you type `@` to mention a file, the bridge sends the phone the names of the files in that project, not their contents.
- **Links.** If you open a link or a browser page on the phone, it opens in your phone's browser, under that browser's own privacy policy.

## Third parties

Shannon itself doesn't collect, sell or share personal data.

The QR scanner (ZXing, an open-source library) runs entirely on the phone and sends nothing anywhere.

Your connection relies on Tailscale, which you install and sign in to separately. It is covered by Tailscale's own privacy policy.

Google Play handles purchases under Google's terms. The developer only receives the usual anonymous sales and install statistics from Google Play.

## Deleting your data

Everything Shannon stores is on your phone, except attachments, which are on your Mac in `~/.local/share/shannon/uploads`; delete that folder to remove them at once. "Disconnect & forget this Mac" in Settings removes the pairing. Uninstalling the app removes everything else. On the Mac, `shannon-bridge uninstall` removes the bridge, and `brew uninstall shannon-bridge` removes its files.

## Children

Shannon is a developer tool and isn't directed at children.

## Changes

Any changes to this policy will be published at this address, with a new date above.

## Contact

Questions about this policy: open an issue at https://github.com/DanielFerrariR/shannon/issues
