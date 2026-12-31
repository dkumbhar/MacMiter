# Try the source preview

MacMiter is a local-first window manager for macOS. The public repository contains MIT source, not a signed or notarized app download. Building requires Xcode and Swift 6.2 or newer. The macOS 14 deployment target compiles, but runtime acceptance on macOS 14 is still pending.

## Pick one job and try it

1. **Find and snap:** Open a handful of dummy windows. Find one by title, then use **Quick Snap → Left Half + Assist…** and choose a second window. Does focus land where expected? Did either window move unexpectedly?
2. **Reconnect your desk:** On two displays, save a disposable layout. Unplug one display, preview restore, and decide whether to skip or explicitly remap the missing display. Can you tell what will move before you confirm?

[Send source preview feedback](https://github.com/dkumbhar/MacMiter/issues/new?template=source_preview.yml). Tell us your macOS version and screen setup, what you actually tried, whether you would repeat the workflow, and what you currently use instead. Please use dummy window titles and don’t upload screenshots, clipboard contents or your real layouts.

## Short announcement draft

> I built MacMiter, a local-first macOS menu bar tool. You can search for a window, snap it beside another, and preview workspace restores across displays. It’s a source preview today, so you’ll need Xcode to build it. I’m looking for a small group of external-monitor users or Windows-to-Mac switchers to try one workflow and tell me where it feels slow or confusing.

Share this as the developer and invite feedback, not votes or stars. Don’t announce a public download until a signed and notarized build passes the [release checklist](RELEASE.md).
