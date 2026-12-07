# BrighText

BrighText lets you write text that truly glows over your photos and videos. The letters are
saved in HDR, so on iPhones with an HDR screen they shine brighter than the white of a normal
photo, just like the highlights in an iPhone HDR video. Pick a photo or video, add your text,
choose how much it glows, and save it back to your Photos.

BrighText is made by **Nino**. © 2026 Nino.

## What you need

- **A Mac** with **Xcode** 26 or newer (free on the Mac App Store).
- **An iPhone** with iOS 18 or newer. The glow shows best on iPhones with an HDR screen
  (iPhone 12 or newer).
- **A free Apple ID** (the same one you use for the App Store is fine). No paid developer
  account is needed.
- **A cable** to connect your iPhone to your Mac.

## Install it on your iPhone

### 1. Get the project

On this GitHub page, click the green **Code** button, then **Download ZIP**, and double-click
the downloaded file to unzip it.

(If you use git, you can instead run
`git clone https://github.com/8tpf8fcd96-png/BrighText.git`.)

### 2. Open it in Xcode

In the unzipped folder, double-click **BrighText.xcodeproj**. Xcode opens the project.

If this is your first time: in Xcode, open **Xcode → Settings → Accounts**, click **+**,
choose **Apple ID**, and sign in.

### 3. Sign the app with your own Apple ID

1. In the left sidebar, click the blue **BrighText** project icon at the top.
2. Under **Targets**, select **BrighText**, then open the **Signing & Capabilities** tab.
3. Make sure **Automatically manage signing** is checked.
4. **Team**: choose your own name, shown as "Your Name (Personal Team)".
5. **Bundle Identifier**: change it to something unique to you, for example
   `com.yourname.brightext`. Use only letters, numbers, dots and dashes.
   (Apple needs every app to have its own identifier, so the original one won't work for you.)

If Xcode still shows a red error here, wait a few seconds; it usually fixes itself once it
has talked to Apple.

### 4. Connect your iPhone

1. Plug your iPhone into the Mac with the cable and unlock it.
2. If the iPhone asks **Trust This Computer?**, tap **Trust** and enter your passcode.
3. At the top of the Xcode window, click the device menu (next to "BrighText") and pick
   **your iPhone** from the list.

### 5. Turn on Developer Mode on the iPhone

This is needed once per iPhone.

1. On the iPhone, open **Settings → Privacy & Security**.
2. Scroll to the bottom and tap **Developer Mode**, then turn it **on**.
3. The iPhone asks to restart. Tap **Restart**, and after it starts again, tap **Turn On**
   and enter your passcode.

(If you don't see Developer Mode, keep the iPhone connected and try step 6 once; the option
appears after Xcode has seen the iPhone.)

### 6. Press Play

In Xcode, press the **Play** button (▶) at the top left. The first time can take a few
minutes. Xcode builds the app and installs it on your iPhone.

### 7. Trust yourself as the developer

The first time, the iPhone won't open the app yet and says it's from an untrusted developer.

1. On the iPhone, open **Settings → General → VPN & Device Management**.
2. Under **Developer App**, tap your Apple ID.
3. Tap **Trust**, then confirm.

Now open **BrighText** from your home screen. Enjoy!

## Good to know

- **The app stops opening after 7 days.** With a free Apple ID, Apple only lets your own
  apps run for 7 days. To fix it, connect the iPhone, open the project in Xcode and press
  **Play** again. Your saved photos and videos are not affected.
- A free Apple ID can have up to **3** of these self-installed apps on one iPhone at a time.
- To get a newer version of BrighText, download the project again and press **Play**.
  Keep your own Team and Bundle Identifier.

## For developers

How the HDR rendering and the exports work is described in
[docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).
