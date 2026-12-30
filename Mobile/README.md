# Agent Notch for iPhone and iPad

[Русский](README.ru.md) · [Agent Notch for Mac](../README.md)

An agent on your laptop has been waiting for 14 minutes. Another on your desktop just asked a question. The oldest request comes first. Tap a row to open that session’s card. **Since your last look** compares it with your previous visit, even if the widget has refreshed several times since then.

## Add a widget

1. Open Agent Notch at least once. To try it without a connection, tap **Explore an example**. Open the first Atlas task, tap **Simulate an update**, go back and reopen that task to see what changed.
2. Touch and hold an empty spot on the Home Screen. Tap **Edit → Add Widget** or **+** and search for **Agent Notch**.
3. Choose medium on iPhone for three rows. The extra large iPad widget groups tasks by computer. Tap a column heading to see that computer’s list.
4. To follow one computer, touch and hold a widget, then tap **Edit Widget → Computer**. Choose **All computers** to clear the filter. Each widget keeps its own selection.

Try both views under **Settings → Add a widget** before adding one. In the **Home** preview, tap a row to open an agent’s card. In **Lock Screen**, tap the count to see who needs you. If nobody is waiting, you’ll see the full list.

Lock Screen widgets show counts only. A clock symbol warns that the data may be out of date.

[Two computers on iPad](Screens/guide-ipad-ru.png) · [What changed in Atlas](Screens/ipad-card-ru.png). The screenshots show fictional tasks in Russian.

## Connect a Mac for updates

Run Agent Notch 0.9.0 or later on your Mac. Use the same Wi-Fi network or a private network that can reach the Mac’s private IPv4 address. Sharing starts off. There’s no cloud relay.

1. On the Mac, open **Agent Notch → Settings → Connection → iPhone & iPad → Set Up…**. Select the private address and enable **Share agent status**.
2. Enter a device name and click **Show one-time QR code**. On the phone or tablet, tap **Scan Mac code**. If you already see a list, open **Settings → Connect Mac**. Allow camera and local network access and confirm the connection.
3. Generate a new code for each device. A code is valid for two minutes and expires on use or when you close the sheet. Keep it private.
4. To add more computers, click **Find paired Orca computers** on the Mac and select the ones you want. The Mac includes both local Agent Notch sessions and local Orca agents. Other computers contribute the agents Orca can see there. SSH and WSL profiles are excluded.

Quitting Agent Notch on the Mac stops sharing and clears the computer selection. Device pairings persist. If the Mac’s address changes, turn sharing off, select the new address, turn sharing back on and pair again.

### How current is the list?

[iOS schedules background updates](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date). To request a snapshot now, use the refresh button on a connected widget or pull down on the list in the app. Check the timestamp in the header. If the Mac goes offline, you’ll see the last snapshot. Each unreachable computer has its own last contact time.

Look inside a parent task to see its helpers. A helper that needs attention also appears in the queue. The list includes tasks completed in the 24 hours before the snapshot. Check the computer’s status in Settings if the list looks incomplete.

Similar entries from Agent Notch and Orca keep their own cards. You can copy the exact Orca session ID when the source provides it. **No ID** means the terminal is visible but a session ID isn’t available yet. An old widget link will never substitute a task with a similar title.

### What gets shared

The snapshot includes computer names, projects, short titles, source, status, activity times and the identifiers needed to link cards. Project names and titles can be sensitive. The snapshot excludes commands, conversation text and project files. Mobile access is read-only. Screen privacy on the Mac leaves details visible on paired devices.

Each device checks the Mac’s TLS certificate against the QR code. The app and widget use a shared, device-only Keychain group without iCloud sync. Unlock your device once after restarting it. To stop future requests, choose **Paired devices → Revoke…** on the Mac. The device learns of revocation when it next connects. Clear local data in the mobile app’s Settings for immediate removal on that device.

## Install a personal Xcode build

Use iOS or iPadOS 17 or later, a full Xcode installation that supports your device, and Python 3. Open [AgentNotch.xcodeproj](AgentNotch.xcodeproj) and choose the **AgentNotch** scheme. Both **AgentNotch** and **AgentNotchWidget** must use the same signing team and Keychain Sharing group. The project leaves the team ID unset. [Personal Team profiles expire after seven days](https://developer.apple.com/help/account/basics/about-your-developer-account). Reinstall with the same team to renew.

First, [pair the device in Xcode and enable Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device). If a trust prompt appears, verify that it refers to your Mac or your own development profile. Keep the device unlocked through the first launch.

Run the commands below from the repository root. Replace `$DEVICE_ID` with the device identifier in Xcode and `$TEAM_ID` with your team ID. The first command allows Xcode to register the device, provision both targets and install the app with its widget.

```sh
python3 scripts/install-mobile.py --device "$DEVICE_ID" --team "$TEAM_ID"
```

### Install on a second device

If you’ve already signed Agent Notch and its widget with one Personal Team on this Mac, you can reuse that team without looking up its ID.

1. Unlock the second device. Check that it’s available in **Xcode → Window → Devices and Simulators**.
2. Double-click [add-mobile.command](../scripts/add-mobile.command) in Finder. Match the model and the last characters of its UDID with Xcode. Devices that already have the app may also appear.
3. Enter the row number and press Return. This lets Xcode register that device with Apple, build the app and widget, and launch the app. Press Return on a blank line to cancel.

The script stops if it finds an existing installation or conflicting signing teams. To list candidates only, run `scripts/add-mobile.command --check`. After installation, [send a one-time snapshot](#load-a-snapshot-without-starting-a-network-service) separately.

### Renew your Personal Team build

On the same Mac, double-click [renew-mobile.command](../scripts/renew-mobile.command) in Finder. Keep the device unlocked. Match the last characters of its UDID in **Xcode → Window → Devices and Simulators**, enter the row number and press Return. Press Return on a blank line to cancel.

The script finds the app and widget profiles for a single Personal Team. Xcode rebuilds from this folder, installs the app on the selected device and opens it. The script sends no snapshot. Check the expiry time at the end. It shows the earlier of the two dates in local time, and Xcode may reuse existing profiles.

Run `scripts/renew-mobile.command --check` to list matching profiles on the Mac for devices known to Xcode. If your device is missing, use the `--team` command above.

### Load a snapshot without starting a network service

On your Mac, open **Settings → Connection → iPhone & iPad → Set Up…**. Leave **Share agent status** off.

1. By default the snapshot includes this Mac and its local Orca agents. Select other paired Orca machines under **Computers** to include them.
2. Unlock the device. Under **One-time snapshot**, click **Choose a device…**. Check the model, the last characters of the device identifier in Xcode and the list of computers. Click **Send snapshot**.
3. Agent Notch restarts on the device. Wait for **Snapshot opened** on the Mac. If you see no confirmation, check the timestamp on the device before retrying. An existing network connection takes precedence over an import.

To send from Terminal, build the Mac app from the same branch with `sh scripts/build.sh`. With the mobile app installed, run the following command.

```sh
python3 scripts/install-mobile.py --device "$DEVICE_ID" --installed \
  --snapshot-from "$PWD/build/AgentsNotch.app"
```

The script uses Xcode to send one snapshot of this Mac, including local Orca agents. It opens the app and checks the timestamp and counts after the list appears. The app removes the transfer file on import. The **Saved** snapshot stays on the device until you load another, connect a Mac or clear it.

To test with fictional sessions, run `sh scripts/test-mobile.sh --loopback`. Network tests use only `127.0.0.1` on this Mac.
