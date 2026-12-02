<p align="center"><img src="docs/img/hero.png" alt="Slate on iPhone: Tonight, Bets and the player"></p>

<p align="center">
  <a href="../../releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/perezreynaldo1226-afk/Slate?label=download&color=0A84FF"></a>
  <img alt="iOS 16+" src="https://img.shields.io/badge/iOS-16%2B-111?logo=apple">
  <img alt="macOS" src="https://img.shields.io/badge/macOS-native-111?logo=apple">
  <img alt="Free" src="https://img.shields.io/badge/price-free-3DDC84">
</p>

# Slate

**A fast, good-looking IPTV player for iPhone and Mac, built for watching live sports.**

Slate does not come with any channels. You bring your own IPTV service (an M3U playlist link, or the Xtream username and password your provider gave you) and Slate makes it nice to watch.

<p align="center"><img src="docs/img/screens.png" alt="Tonight, Player, Channels and Bets screens"></p>

## What it does

**iPhone**
- **Tonight**: the games on right now, pulled from your channels and matched to live scores, with a muted live preview at the top.
- **Switcher**: pick up to 4 games. They all keep playing in the background (muted), and a sideways swipe flips between them instantly.
- **Don't-miss card**: suggests a close game. It never switches for you, and you can turn it off.
- **Channels**: search everything, star favorites, browse by group.
- **Player**: picture-in-picture, AirPlay, ±10 s, Go live, pinch to fill, swipe down to close. In full screen, slide the left edge for brightness and the right edge for volume.
- **Spoiler delay**: scores wait a few seconds so they don't beat your stream.
- **Home Screen widget** with live scores, plus the live score on the **Lock Screen and in the Dynamic Island** while you watch.
- **Saves battery and data**: in Low Power Mode, when the phone is hot, or on cellular with data saver on, only the game on screen keeps playing.
- **Works with Slate on your Mac** (same Wi-Fi): copy your TV service over, send a game to the Mac, take the Mac's game with you, or use the phone as a remote.

**Mac**
- One big screen plus three small ones, live scores, a guide, and keyboard control. It's built on Apple's own video engine, so there's nothing extra to install.

<p align="center"><img src="docs/img/player.png" width="300" alt="The player with a live score and open bets"></p>
<p align="center"><sub>The player: the game on top, a spoiler-safe score, and your open bets. Tap <b>Watch</b> on any leg to jump to that game.</sub></p>

## Get it on your iPhone

Slate isn't on the App Store. You install it yourself with **[AltStore](https://altstore.io)** or **[SideStore](https://sidestore.io)**. Both are free and work with a free Apple ID; the app needs a refresh every 7 days, which AltStore and SideStore can do for you automatically.

1. Set up AltStore or SideStore on your iPhone (each one has a short guide on its site).
2. Download **Slate.ipa** from the [latest release](../../releases/latest) on your iPhone.
3. Open it with AltStore / SideStore (Share ▸ AltStore, or the **+** button in My Apps).
4. Open Slate, then type in your playlist link or your Xtream login, or scan the QR code from your provider. You can also copy it from Slate on your Mac.

**Or add the source** so updates show up in AltStore by themselves:
```
https://raw.githubusercontent.com/perezreynaldo1226-afk/Slate/main/altstore.json
```

Requires iOS 16 or later. The Lock Screen live score needs iOS 16.1 or later.

## Betting is optional: DeVig

If you bet, Slate can show your open bets right next to the game you're watching, light up a leg the moment it hits, and put your bets on the widget.

That part comes from **[DeVig](https://devigai.pages.dev)**. Make an account there, get your TV code (DeVig ▸ Settings ▸ TV code), and paste it into Slate ▸ More ▸ DeVig. If you never link DeVig, Slate is just a really good IPTV player.

## Privacy

- Your playlist link, login and DeVig code stay on your device: in the Keychain on iPhone, and in a private file only your user account can read on the Mac.
- Slate has no accounts, no analytics, and no server of its own. It only talks to your IPTV provider, ESPN's public scoreboard for scores, DeVig if you linked it, and Slate on your own Mac.
- The Mac link only works on your Wi-Fi, and only after you type the 4-digit code the Mac shows you.

## Build it yourself

**iPhone:** every push to `main` builds an unsigned `Slate.ipa` on GitHub Actions ([workflow](.github/workflows/ios.yml)). Pushing a tag like `v1.1` publishes a release with the ipa attached. To build locally (Xcode 16 or later):
```sh
brew install xcodegen
cd ios && xcodegen generate && open Slate.xcodeproj
```

**Mac:** `./build.sh` (needs the Xcode command line tools). It builds `build/Slate.app` and copies it to `/Applications`.

## Good to know

- Team logos are off by default. Slate shows short team and channel initials instead.

- Most IPTV providers limit how many streams can play at once. If a pick in the switcher says **Not loading**, you've probably hit your plan's limit. Remove a pick or upgrade your plan.
- Only use Slate with a service you're allowed to watch.

## About the screenshots

The screenshots come from Slate's built-in demo mode (`-demo tonight|channels|bets|player`), which a [GitHub workflow](.github/workflows/screens.yml) runs in the iOS Simulator. The teams, scores, channels and bets are all made up. The video is short, freely licensed clips of amateur games from [Wikimedia Commons](https://commons.wikimedia.org): a public-domain U.S. Navy basketball game, touch rugby by The University of Auckland (CC BY 2.5), rugby by Txo (CC BY-SA 4.0) and amateur soccer from above by Maximilian Schönherr (CC BY-SA 4.0). The clips are only cut, cropped and looped. Full sources are in [.github/demo-media.txt](.github/demo-media.txt).
