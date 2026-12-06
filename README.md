[YTMU+Latest]: https://github.com/Mark02-2012/MaxMusic/releases/download/MaxMusic_9.37.2_2.4.1_(93)/MaxMusic_2.4.1_9.37.2.ipa

[YTMUlatest]: https://github.com/Mark02-2012/MaxMusic/releases/download/YTMU_9.37.2_2.4.1_(95)/YTMusicUltimate_2.4.1_9.37.2.ipa

[YTMU+no-YMP]: https://github.com/Mark02-2012/MaxMusic/releases/download/MaxMusic_9.37.2_2.4.1_(94)/MaxMusic_no_YMP_2.4.1_9.37.2.ipa

# Music-attempt

Music-attempt is a fork of [MaxMusic](https://github.com/Mark02-2012/MaxMusic) and [YTMusicUltimate](https://github.com/dayanch96/YTMusicUltimate) for YouTube Music on iOS. It adds a Downloads library, offline playback, and installable links to online music catalogs.

## What’s in this fork

- **Downloads Home** has library shortcuts, recently played tracks, and a mini-player. Playlist pages include cover mosaics and controls to play, shuffle, add, sort, and remove tracks.
- **App layouts** include System, Studio, and Hi-Fi. Choose one in **YTMusicUltimate → App layout**. Studio and Hi-Fi show the Downloads dashboard and playlist pages.
- **Music sources** can import local audio through Files or download individual tracks from an installed HTTPS catalog. Both routes add MP3 or M4A files to the same library.

| Downloads Home and playlist detail | Downloads library and offline player |
| --- | --- |
| ![Mockup of Downloads Home and a playlist](Resources/music-dashboard-preview.png) | ![Mockup of the Studio library and offline player](Resources/music-player-preview.png) |

*Design mockups with sample artwork and tracks.*

## Install or build

This repository builds an arm64 iOS tweak. A rootful or rootless package must match your jailbreak. The sideloading build produces a tweak package for IPA assembly through the [IPA workflow](.github/workflows/main.yml). That workflow requires a compatible YouTube Music IPA. The [DEB workflow](.github/workflows/debgenerator.yml) builds the tweak package separately.

Upstream releases and prior versions are available from [MaxMusic](https://github.com/Mark02-2012/MaxMusic/releases) and [YTMusicUltimate](https://github.com/ginsudev/YTMusicUltimate/releases). Use this repository’s source to build the features documented here.

## Bug reporting

Use [this repository’s Issues page](https://github.com/hahaha103413-byte/Music-attempt/issues). Include your iOS and YouTube Music versions, install method, selected layout, and steps to reproduce the issue.

## Import music from Files

In YouTube Music, open **Downloads** and tap the folder-plus icon. In Studio and Hi-Fi layouts, you can also tap **Add music** on Downloads Home. Choose **Files**, then select one or more MP3 or M4A files from a location such as On My iPhone or iCloud Drive. Imports appear under Tracks and can play offline or be added to playlists. If an import shares a name with a track already in your library, the app saves it under a numbered filename.

Files is the first built-in music source. Developers can add another source by implementing the `YTMMusicSource` interface and registering it in `YTMBuiltInMusicSources()`. The source supplies local audio files, and the shared importer validates and saves them.

## Install a music module link

Open **Downloads → Music sources → Add Module Link** and paste an HTTPS URL that serves a version 1 JSON manifest. Open the installed module in **Music sources**, search its catalog by title or artist, and tap a track to import it. The catalog refreshes every time you open the module. To uninstall it, open the module and tap **Remove**. Previously imported tracks stay in Downloads.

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

## Validation

The Cloud build check compiles the full arm64 tweak with Theos and the iOS 16.5 SDK, then checks the package metadata, file layout, host-app filter, and embedded binary signature. The checks cover rootful, rootless, and rootless with sideloading hooks. Cloud runs Linux, so the following checks still require a compatible iPhone with YouTube Music installed:

- Open settings and switch between System, Studio, and Hi-Fi. Reopen Downloads and verify the chosen layout persists.
- Import MP3 and M4A files from Files. Try duplicate filenames and an invalid audio file, then verify playback and library state.
- Install an HTTPS module link, search its catalog, import a track, and remove the module. Confirm the imported track stays in Downloads.
- Create a playlist, add and remove tracks, sort it, and test Play and Shuffle. Check the mini-player, queue, seeking, repeat, and playback with the phone locked.

Music-attempt is an independent modification. Google, YouTube Music, and their marks belong to their respective owners.

## How to build a YTMusicUltimate and MaxMusic IPA by yourself using Github actions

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
