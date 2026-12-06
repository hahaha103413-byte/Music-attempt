[YTMU+Latest]: https://github.com/Mark02-2012/MaxMusic/releases/download/MaxMusic_9.37.2_2.4.1_(93)/MaxMusic_2.4.1_9.37.2.ipa

[YTMUlatest]: https://github.com/Mark02-2012/MaxMusic/releases/download/YTMU_9.37.2_2.4.1_(95)/YTMusicUltimate_2.4.1_9.37.2.ipa

[YTMU+no-YMP]: https://github.com/Mark02-2012/MaxMusic/releases/download/MaxMusic_9.37.2_2.4.1_(94)/MaxMusic_no_YMP_2.4.1_9.37.2.ipa

# Music-attempt

Music-attempt is a standalone iOS and Android music library and offline player for files you own and tracks from user-installed HTTPS modules. The standalone app has its own library, playlists, and settings. It grew out of the [MaxMusic](https://github.com/Mark02-2012/MaxMusic) and [YTMusicUltimate](https://github.com/dayanch96/YTMusicUltimate) projects.

> **Vibe-coded project.** Music-attempt was built with AI assistance. These are experimental preview builds, and on-device testing is still pending.

## Downloads

| Platform | Preview build | Installation |
| --- | --- | --- |
| iOS 15+ (arm64) | [MusicAttempt.ipa](https://github.com/hahaha103413-byte/Music-attempt/releases/download/v1.2.0/MusicAttempt.ipa) | Sign or re-sign with a compatible iOS sideloading tool. |
| Android 8+ (API 26) | [MusicAttempt.apk](https://github.com/hahaha103413-byte/Music-attempt/releases/download/v1.2.0/MusicAttempt.apk) | Debug-signed APK for sideloading. |

See the [v1.2.0 preview release](https://github.com/hahaha103413-byte/Music-attempt/releases/tag/v1.2.0) for verification details and checksums.

## What’s in the app

- **Downloads Home** has library shortcuts, recently played tracks, and a mini-player. Playlist pages include cover mosaics and controls to play, shuffle, add, sort, and remove tracks.
- **App layouts** include System, Studio, and Hi-Fi. Choose one from **Layout** in the navigation bar. Studio and Hi-Fi show the dashboard and playlist pages.
- **Music sources** can import local audio through Files or download tracks from installed JSON catalogs and 8Spine modules. Imported tracks appear in the same offline library.

| Downloads Home and playlist detail | Downloads library and offline player |
| --- | --- |
| ![Mockup of Downloads Home and a playlist](Resources/music-dashboard-preview.png) | ![Mockup of the Studio library and offline player](Resources/music-player-preview.png) |

*Design mockups with sample artwork and tracks.*

## Install or build

The standalone app targets **arm64 devices running iOS 15 or later**. Build it with Theos, the iOS 16.5 SDK, and an iOS-capable toolchain:

```sh
make -f Makefile.standalone -j4 standalone-ipa FINALPACKAGE=1
```

The output is `packages/MusicAttempt.ipa`. The [standalone GitHub Actions workflow](.github/workflows/standalone.yml) can also build it. For installation on a standard iPhone, use an iOS signing and sideloading tool or a development provisioning setup. Existing tweak downloads and settings live in the host app’s separate container. Export tracks you want to keep and import them through Files.

The legacy YouTube Music tweak is still available as a separate build through the [IPA workflow](.github/workflows/main.yml) and [DEB workflow](.github/workflows/debgenerator.yml).

Upstream releases and prior versions are available from [MaxMusic](https://github.com/Mark02-2012/MaxMusic/releases) and [YTMusicUltimate](https://github.com/ginsudev/YTMusicUltimate/releases). Use this repository’s source to build the features documented here.

## Android APK

Music-attempt also runs as a standalone Android app on **Android 8.0 (API 26) or later**. Open **Modules → Add Module Link** to install an HTTPS JSON catalog or 8Spine module, or use **Add music → Files** to import local audio. Imported songs play from the offline Library, and the Playlists tab groups them for playback or shuffle.

To build the APK, install a JDK, Android SDK Platform 35, and Android Build Tools 35.0.0. Set `ANDROID_SDK_ROOT` to the SDK directory and run:

```sh
bash Android/build-apk.sh
```

The script writes `packages/MusicAttempt.apk`, signed with a local debug key for sideloading. Use the same key for updates to an existing Android installation.

## Bug reporting

Use [this repository’s Issues page](https://github.com/hahaha103413-byte/Music-attempt/issues). Include your iOS version, install method, selected layout, and steps to reproduce the issue. For legacy tweak reports, include the YouTube Music version.

## Import music from Files

Open Music-attempt and tap the folder-plus icon in the library. In Studio and Hi-Fi layouts, you can also tap **Add music** on Home. Choose **Files**, then select one or more MP3 or M4A files from a location such as On My iPhone or iCloud Drive. Imports appear under Tracks and can play offline or be added to playlists. If an import shares a name with a track already in your library, the app saves it under a numbered filename.

Files is the first built-in music source. Developers can add another source by implementing the `YTMMusicSource` interface and registering it in `YTMBuiltInMusicSources()`. The source supplies local audio files, and the shared importer validates and saves them.

## Install a music module link

Open **Music sources → Add Module Link** and paste an HTTPS URL that serves a version 1 JSON manifest. Open the installed module in **Music sources**, search its catalog by title or artist, and tap a track to import it. The catalog refreshes every time you open the module. To uninstall it, open the module and tap **Remove**. Previously imported tracks stay in Downloads.

Host a JSON file like this on an HTTPS server and replace the URLs with direct links to MP3 or M4A files you can share:

```json
{
  "version": 1,
  "name": "My music catalog",
  "tracks": [
    {
      "title": "Quiet Signals",
      "artist": "Mira Vale",
      "url": "https://music.example/quiet-signals.mp3"
    },
    {
      "title": "Waterline",
      "artist": "Juniper Field",
      "url": "https://music.example/downloads/waterline",
      "format": "m4a"
    }
  ]
}
```

`artist` is optional. Include `format` when the URL path has no MP3 or M4A extension. Direct audio links and redirects must use HTTPS. Modules can list up to 1,000 tracks, with a 512 KiB manifest limit and a 100 MiB limit per track. This format describes catalogs and audio links. It does not execute scripts or fetch songs from streaming-page URLs.

## Import and save module files

Download the [demo module file](https://github.com/hahaha103413-byte/Music-attempt/releases/download/v1.1.0/demo-module.json) to try the file workflow. It contains a link to a short test tone.

- **iOS:** Open **Music sources → Import Module File** and pick a file from Files. To export a module, open it and choose **Options → Save Module File**, then choose **Save to Files** or a share destination.
- **Android:** Open **Modules → Import Module File** and pick a file. To export, open the module’s **⋯** menu and choose **Save Module File**.

Both apps accept version 1 JSON catalogs and `.8spine` files up to 512 KiB. Imported modules are copied into app storage, so the original file can be moved or deleted. Import individual tracks to save them for offline playback.

## 8Spine modules

Paste `https://8spine-modules.pages.dev/` in **Add Module Link** to add the modules listed in the 8Spine directory. If the index is unavailable, the app adds **Cerberus**, **Qobuz (Squid.wtf)**, and **Torrentio Music (TorBox)** from the public repository snapshot. You can also paste a direct `.8spine` link or import the downloaded file.

Open a module and search by title or artist. For Torrentio Music, enter your TorBox API key under **Settings** before resolving a track or opening **Cloud library**. You can also browse the files in an existing cloud item. The optional Prowlarr connection requires an HTTPS URL. Settings apply while the module is open, and its code receives the keys you enter for provider requests. Use module files from sources you trust.

The runtime uses the 8Spine template-export format and calls its search and playback functions. It imports direct HTTPS audio files in supported formats, including MP3, M4A, and FLAC. Provider accounts, available tracks, and service uptime determine what can be downloaded. Android needs an up-to-date System WebView.

### 8Spine credits

Full credit for the original 8Spine module system and the Module Library goes to the **8Spine developers and contributors**, including **morgk2**. **Jawsh (Jawsh777)** authored the published **Cerberus**, **Qobuz (Squid.wtf)**, and **Torrentio Music** modules. Music-attempt runs those original module files. [8Spine Module Library](https://8spine-modules.pages.dev/) · [8Spine releases](https://github.com/morgk2/8spine-releases) · [Jawsh777’s original modules](https://github.com/Jawsh777/8spine-modules)

## Validation

Host tests ran the published Cerberus, Qobuz, and Torrentio Music module files with simulated provider responses. The tests covered search, audio URL resolution, and TorBox cloud browsing and file selection. Live provider downloads and on-device playback still need testing. On a compatible iOS or Android device, check:

- On iOS, switch between System, Studio, and Hi-Fi from the Layout menu. Reopen Downloads and verify the chosen layout persists.
- Import MP3 and M4A files from Files. Try duplicate filenames and an invalid audio file, then verify playback and library state.
- Install an HTTPS module link, search its catalog, import a track, and remove the module. Confirm the imported track stays in Downloads.
- Create a playlist, add and remove tracks, sort it, and test Play and Shuffle. Check the mini-player, queue, seeking, repeat, and playback with the phone locked.

Music-attempt is an independent modification. Google, YouTube Music, and their marks belong to their respective owners.

## Legacy tweak: build a YTMusicUltimate or MaxMusic IPA using GitHub Actions

>[!NOTE]
>If this is your first time here, start from step 1.
>
>If you already forked my repository and built an IPA before, skip steps 1 and 2. Instead, click on the "Sync fork" button to get the latest version of the tweaks and continue through step 3.

1. Fork this repository using the fork button on the top right.
2. On your forked repository, go to Repository Settings > Actions, enable Read and Write permissions.
3. Go to the Actions tab on your forked repo, click on "Build and Release YTMusicUltimate and MaxMusic" located on the left side. Click "Run workflow" button located on the right side.
4. Find a decrypted YTMusic .ipa file (read [this](#how-to-find-decrypted-youtube-music-ipas) if you don't know where to find one) and upload it to a file provider (filebin.net, Dropbox or catbox.moe is recommended; IF YOU USED DROPBOX, YOU HAVE TO CHANGE THE FINAL PART OF THE LINK FROM dl=0 TO dl=1). Paste the url to the necessary field, select the extra tweaks you want and click "Run workflow".
5. Wait for the build to finish. You can download the tweaked IPA from the releases section of your forked repo. (If you can't find the releases section, go to your forked repo and add /releases to the url. i.e github.com/user/YTMUltimatePLUS/releases)

## How to find decrypted YouTube Music IPAs

**If you have Telegram:**
1. Open Telegram
2. Search for "Eevee IPA Decrypter bot"
3. Start the bot and send him the link for YouTube Music on App Store
4. He will send you the latest YouTube Music decrypted IPA

**If you don't have Telegram/want another version of YouTube Music:**
> [!NOTE]
> For this make sure to disable all adblocks you have (NextDNS, ADGuard, Brave Shields, uBlock Origin etc.)

1. Open your browser and search "Decrypt Day"
2. Click the first link (It should be like decrypt . day the link, without spaces of course)
3. On the search bar, type "YouTube Music", click on "Search" and YouTube Music
4. Scroll down and click on "Download for free" to download the latest available version immediately, click on "Previous versions" instead to download older versions

## IPA building troubleshooting (I can't build the IPA/Github action fails/I can't find the releases section etc.)

99.9% of the time, the culprit is the IPA URL you provided. You HAVE TO provide a decryped IPA. It cannot be any other extension, it has to be a **.ipa** file. Find a decrypted YTMusic IPA (refer to [this](#how-to-find-decrypted-youtube-music-ipas)), upload it to filebin.net, Dropbox or catbox.moe (IF YOU USED DROPBOX, YOU HAVE TO CHANGE THE FINAL PART OF THE LINK FROM dl=0 TO dl=1), give the direct link to the GitHub action. If you find a working ipa and upload it properly, everything will start working perfectly, pinky promise.

If the github action works and you cannot find where you can download the result, you need to add /releases to the url of your forked repository. It'll probably look like this: https://github.com/YOURUSERNAME/YTMUltimatePLUS/releases, don't forget to replace the YOURUSERNAME part with your username on GitHub. It may seem invisible but if the github action is successful, IPA will be there as a draft relelase.

## So.. What is MaxMusic
MaxMusic is simply a fork of the original [YTMusicUltimate](https://github.com/Dayanch96/YTMusicUltimate) by [Dayanch96](https://github.com/Dayanch96), but with more integrated tweaks and with custom downloads features.

## MaxMusic versions changelog
 * **1.0 (May 29 2026)**:
  <p>First release, added Return-YouTube-Music-Dislikes, YTMABConfig, YouMusicPiP and VolumeBoostYT</p>
  
 * **1.1 (September 1 2026)**:
   <p>Changed name from YTMUltimate+ to MaxMusic</p>

  * **1.2 (October 9 2026)**:
   <p>Custom YTMusicUltimate tweak:
      
       - Added new custom download tab design, offline playlists and custom offline player for downloaded songs (all with Liquid Glass; credits to @Ilhamaji)
       - New trash bin button to delete songs in download tab
       - Working downloads in newer versions of YT Music
       - New feature "Download All Playlist Tracks" but still not working, will fix in 1.3 (still not fixed in 1.3 :( )</p>
       
  * **1.3 (November 9 2026)**:
  <p>• Created by myself and added a new fork of Return-YouTube-Music-Dislikes, named Return YTMusic Dislikes MaxMusic, that offers a new feature "Auto Skip Disliked Songs". You can find its settings in YouTube Music > Account

• Added a new tweak for the Last.fm Scrubbler feature, link here (REQUIRES LOGGING IN/CREATING A PERSONAL ACCOUNT TO USE THE APP)

• Removed YouMusicPiP from my pre-compiled IPAs, but you can still integrate it by yourself with GitHub Actions</p>

## Added tweaks
>[!NOTE]
>All added tweaks preferences can be found in YTMusic > Account, except for VolumeBoostYT, YouMusicPiP and YTMABConfig (Because them don't have a preferences section in settings or have it in YTMusic > Account > Settings).
>
>YTMusicUltimate preferences can be
found in YTMusic > Account.
  
 <details>
  <summary>Return-YouTube-Music-Dislikes</summary>
   <p>Return-YouTube-Music-Dislikes is a tweak based on Return-YouTube-Dislikes that permit to view dislikes in YouTube Music app</p>
     <p><a href="https://github.com/PoomSmart/Return-YouTube-Music-Dislikes">Official repository</a> by <a href="https://github.com/PoomSmart">PoomSmart</a></p>
     <p><a href="https://github.com/Mark02-2012/RYMD-MaxMusic">My fork of it</a> (the one I'm using in MaxMusic)</p>
   </details>

  <details>
   <summary>YTMABConfig</summary>
    <p>YTMABConfig is a tweak that permit to view and change A/B flags of YouTube Music</p>
     <p><a href="https://github.com/PoomSmart/YTMABConfig">Official repository</a> by <a href="https://github.com/PoomSmart">PoomSmart</a></p>
  </details>

  <details>
   <summary>YouMusicPiP</summary>
   <p>YouMusicPiP is a tweak based on YouPiP that enable PiP in YouTube Music when you select video mode on the song and exit from the app</p>
     <p><a href="https://github.com/PoomSmart/YouMusicPiP">Official repository</a> by <a href="https://github.com/PoomSmart">PoomSmart</a></p>
  </details>

   <details>
     <summary>VolumeBoostYT</summary>
     <p>VolumeBoostYT is a tweak that was created for YouTube, but it's also compatible with YouTube Music, that permit to adjust and boost your volume from 0 to 2000% with gestures</p>
     <p><a href="https://github.com/VasirakCalgux/VolumeBoostYT">Official repository</a> by <a href="https://github.com/VasirakCalgux">VasirakCalgux</a></p>
   </details>

   <details>
     <summary>Last.fm Scrobbler</summary>
     <p>Last.fm Scrobbler for YouTube Music</a> is a tweak to port the <a href="last.fm">Last.fm</a> scrubbler feature on YouTube Music</p>
     <p><a href="https://github.com/ImMALWARE/ios-yt-music-last.fm">Official repository</a> by <a href="https://github.com/ImMALWARE">ImMALWARE</a></p>
   </details>
