# Music-attempt

Music-attempt is a standalone music library and offline player for iOS and Android. Add audio from your device or install an 8Spine module or JSON catalog, then organize imported tracks into playlists. The mobile app runs independently of YouTube Music.

> **Vibe-coded project.** Music-attempt was built with AI assistance. The downloads below are experimental preview builds.

## Download v1.2.2 Preview

| Platform | Download | Installation |
| --- | --- | --- |
| Android 8+ | [MusicAttempt.apk][apk] | Install the debug-signed APK. Keep Android System WebView up to date for 8Spine modules. |
| iOS 15+ (arm64) | [MusicAttempt.ipa][ipa] | Sign or re-sign the IPA with a compatible iOS sideloading tool. |

The release page lists changes and SHA-256 checksums. [v1.2.2 release notes][release] · [All releases][releases]

## Library and playback

- Import MP3 or M4A files, create playlists, sort tracks, and play or shuffle your library offline.
- On iOS, choose **System**, **Studio**, or **Hi-Fi** in the **Layout** menu. Studio and Hi-Fi include a Home dashboard with recently played tracks and a mini-player.
- On Android, switch between **Library**, **Playlists**, and **Modules**.
- Open **For You** or **Equalizer** from **Library** on Android or the **Listening** menu on iOS. Recommendations use recent listening to suggest tracks from your downloads.
- Tap a module result that matches a downloaded track to play the saved copy directly.

| iOS Home and playlists | iOS library and player |
| --- | --- |
| ![Home dashboard and playlist detail mockup](Resources/music-dashboard-preview.png) | ![Library and offline player mockup](Resources/music-player-preview.png) |

*Design mockups with sample artwork and tracks.*

## Get music into the app

For local audio, choose **Files** from the **Music sources** menu on iOS or **Add music** on Android. To install a module, open **Music sources** on iOS or the **Modules** tab on Android.

| What you have | What to do |
| --- | --- |
| 8Spine directory | Choose **Add Module Link** and paste `https://8spine-modules.pages.dev/`. |
| Direct `.8spine` or JSON catalog link | Choose **Add Module Link** and paste the HTTPS URL. |
| Downloaded `.8spine` or JSON catalog file | Choose **Import Module File** and select the file. |

Open an installed module, search by title or artist, and tap a track to import it for offline playback. Choose **Save Module File** from the module’s options menu to export it. Tracks you already imported stay in your library after you remove a module.

### 8Spine support

The directory fallback includes **Cerberus**, **Qobuz (Squid.wtf)**, and **Torrentio Music (TorBox)**. The shared runtime loads 8Spine template-export modules that provide search and direct HTTPS audio links. [8Spine Module Library][8spine-library]

For Torrentio Music, open the module’s **Settings** and enter your TorBox API key before resolving tracks or opening **Cloud library**. The optional Prowlarr connection uses HTTPS. Settings apply while the module is open, and the module receives the credentials you enter. Use module files from sources you trust.

The three published modules passed search and audio-link tests with simulated provider responses. TorBox also passed cloud browsing and file selection. Live provider downloads and on-device playback remain unverified.

### JSON catalogs

Try the demo catalog to import a short test tone. To make a catalog, start with the version 1 JSON example and use direct HTTPS links to MP3 or M4A files. The `artist` field is optional. Use `format` when the URL has no audio file extension. Catalogs support up to 1,000 tracks. Module files are limited to 512 KiB and track downloads to 100 MiB. [Download the demo module][demo] · [View the JSON example](Examples/demo-module.json)

## Build from source

**Android:** Set `ANDROID_SDK_ROOT` to an SDK with Platform 35 and Build Tools 35.0.0. With a JDK installed, run the command below. The script writes `packages/MusicAttempt.apk` and keeps a local debug key for future updates.

```sh
bash Android/build-apk.sh
```

**iOS:** Use Theos with the iOS 16.5 SDK and an iOS-capable toolchain. The build writes `packages/MusicAttempt.ipa`. [Standalone iOS workflow](.github/workflows/standalone.yml)

```sh
make -f Makefile.standalone -j4 standalone-ipa FINALPACKAGE=1
```

## Report a problem

Include the app version, device, OS version, and steps to reproduce the problem. For module issues, include the module name and the error shown in the app. [Open an issue][issues]

## Credits

Full credit for the original 8Spine module system and the Module Library goes to the **8Spine developers and contributors**, including **morgk2**. **Jawsh (Jawsh777)** authored the Cerberus, Qobuz (Squid.wtf), and Torrentio Music modules. Music-attempt runs those original module files. [8Spine releases][8spine-releases] · [Jawsh’s original modules][jawsh-modules]

Music-attempt grew out of **MaxMusic** and **YTMusicUltimate**. The repository still contains separate workflows for the legacy YouTube Music tweak. [MaxMusic][maxmusic] · [YTMusicUltimate][ytmu] · [Legacy IPA workflow](.github/workflows/main.yml) · [Legacy DEB workflow](.github/workflows/debgenerator.yml)

[apk]: https://github.com/hahaha103413-byte/Music-attempt/releases/download/v1.2.2/MusicAttempt.apk
[ipa]: https://github.com/hahaha103413-byte/Music-attempt/releases/download/v1.2.2/MusicAttempt.ipa
[release]: https://github.com/hahaha103413-byte/Music-attempt/releases/tag/v1.2.2
[releases]: https://github.com/hahaha103413-byte/Music-attempt/releases
[demo]: https://github.com/hahaha103413-byte/Music-attempt/releases/download/v1.1.0/demo-module.json
[issues]: https://github.com/hahaha103413-byte/Music-attempt/issues/new/choose
[8spine-library]: https://8spine-modules.pages.dev/
[8spine-releases]: https://github.com/morgk2/8spine-releases
[jawsh-modules]: https://github.com/Jawsh777/8spine-modules
[maxmusic]: https://github.com/Mark02-2012/MaxMusic
[ytmu]: https://github.com/dayanch96/YTMusicUltimate
