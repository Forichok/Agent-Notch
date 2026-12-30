#!/usr/bin/env python3
"""Install a development build on one paired device using Xcode. No public distribution."""
import argparse
import datetime
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
APP_ID = "com.forichok.agentnotch.mobile"
CACHE = "Library/Caches/AgentNotch."


class Failure(Exception):
    pass


def run(argv, label, timeout=60):
    # Provisioning and device tools print account names, device IDs and local paths.
    # Return only a classification on failure. Never echo their raw output.
    try:
        p = subprocess.run(argv, capture_output=True, timeout=timeout, cwd=ROOT)
    except subprocess.TimeoutExpired:
        raise Failure(f"{label} timed out") from None
    if p.returncode:
        text = (p.stdout + p.stderr).lower().decode(errors="ignore")
        causes = [
            ("locked", "unlock the device and retry"),
            ("not trusted", "check developer profile trust on the device"),
            ("untrusted", "check developer profile trust on the device"),
            ("has not been explicitly trusted", "check developer profile trust on the device"),
            ("developer mode", "check Developer Mode on the device"),
            ("provisioning profile", "check code signing and the selected device in Xcode"),
            ("not found", "file or device not found"),
            ("timed out", "connection timed out"),
        ]
        reason = next((message for token, message in causes if token in text), "see Xcode Devices and Simulators")
        raise Failure(f"{label} failed ({p.returncode}), {reason}")
    return p.stdout


def device_tool(*args, timeout=45):
    data = run(["xcrun", "devicectl", *args, "--quiet", "--timeout", str(timeout), "--json-output", "-"],
               " ".join(args[:3]), timeout + 10)
    return json.loads(data)["result"]


def select(devices, target):
    matches = [d for d in devices if d["connectionProperties"].get("pairingState") == "paired"
               and d["hardwareProperties"].get("platform") == "iOS"
               and target in (d["identifier"], d["hardwareProperties"].get("udid"),
                              d["hardwareProperties"].get("productType"))]
    if len(matches) != 1:
        raise Failure("Select one paired iPhone or iPad. Use its Xcode device identifier if models repeat.")
    return matches[0]


def build(team, device, *, derived_data=None, register=True):
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise Failure("Expected an Xcode development team ID")
    dest = derived_data or ROOT / ".build/mobile-install"
    registration = ["-allowProvisioningDeviceRegistration"] if register else []
    run(["xcodebuild", "-project", "Mobile/AgentNotch.xcodeproj", "-scheme", "AgentNotch",
         "-configuration", "Release", "-destination", "id=" + device["hardwareProperties"]["udid"],
         "-destination-timeout", "45", "-derivedDataPath", str(dest),
         "-disableAutomaticPackageResolution", "-skipPackageUpdates",
         "-allowProvisioningUpdates", *registration,
         "DEVELOPMENT_TEAM=" + team, "build"], "Personal build", timeout=600)
    return dest / "Build/Products/Release-iphoneos/AgentNotch.app"


def validate(app, udid, expected_team=None):
    group = None
    expiries = []
    for target, bundle in [(app, APP_ID), (app / "PlugIns/AgentNotchWidget.appex", APP_ID + ".widget")]:
        info = plistlib.loads((target / "Info.plist").read_bytes())
        if info["CFBundleIdentifier"] != bundle:
            raise Failure("Unexpected bundle identifier")
        run(["codesign", "--verify", "--strict", str(target)], "Signature check")
        profile = plistlib.loads(run(["security", "cms", "-D", "-i", str(target / "embedded.mobileprovision")],
                                     "Development profile check"))
        entitlements = plistlib.loads(run(["codesign", "-d", "--entitlements", ":-", str(target)], "Entitlements"))
        if udid not in profile.get("ProvisionedDevices", []) or profile["ExpirationDate"] <= datetime.datetime.utcnow():
            raise Failure("The profile is expired or does not include that device")
        if expected_team is not None and (profile.get("TeamIdentifier") != [expected_team]
                or profile.get("TimeToLive") != 7 or profile.get("Entitlements", {}).get("get-task-allow") is not True
                or profile["Entitlements"].get("application-identifier") != expected_team + "." + bundle
                or entitlements.get("application-identifier") != expected_team + "." + bundle):
            raise Failure("Xcode did not sign both targets with the matching Personal Team")
        expiries.append(profile["ExpirationDate"])
        key = info["MobileKeychainGroup"]
        if (key not in entitlements["keychain-access-groups"] or (group and group != key)
                or entitlements["application-identifier"].split(".", 1)[-1] != bundle):
            raise Failure("The app and widget require the same Keychain Sharing group")
        group = key
    if expected_team is None:
        print("Signed app and widget checked. Profile expiry", min(expiries).date(), flush=True)
    return min(expiries)


def results(frame):
    if frame.get("version") != 1 or len(frame["hosts"]) != 1:
        raise Failure("Expected one local computer in the snapshot")
    rows = frame["hosts"][0]["agents"]
    return {"version": 1, "generatedAt": frame["generatedAt"], "computers": 1, "agents": len(rows)}


def export(mac, directory):
    info = plistlib.loads((mac / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != "com.forichok.agents-notch" or info["CFBundleExecutable"] != "AgentsNotch":
        raise Failure("Select the Agent Notch Mac application")
    run(["codesign", "--verify", "--strict", str(mac)], "Mac signature check")
    path = directory / "AgentNotch.snapshot"
    run([str(mac / "Contents/MacOS/AgentsNotch"), "--export-mobile-snapshot", str(path)], "Local export", timeout=120)
    if path.is_symlink() or path.stat().st_mode & 0o077:
        raise Failure("Expected a private file")
    frame = json.loads(path.read_bytes())
    expected = results(frame)
    rows = frame["hosts"][0]["agents"]
    source = sum(row["source"] == "orca" for row in rows)
    print("Local only. Agent Notch", len(rows) - source, "Orca", source,
          "awaiting attention", sum(r["state"] in ("waiting", "blocked", "error") for r in rows),
          "coverage", frame["hosts"][0]["health"], flush=True)
    return path, expected


def launch_and_verify(device, mac=None):
    domain = ["--device", device, "--domain-type", "appDataContainer", "--domain-identifier", APP_ID]
    with tempfile.TemporaryDirectory(prefix="agent-notch-mobile-") as work:
        if mac:
            snapshot, expected = export(mac, Path(work))
            device_tool("device", "copy", "to", *domain, "--source", str(snapshot), "--destination", CACHE + "snapshot")
            print("One-time snapshot delivered to the application container", flush=True)
        device_tool("device", "process", "launch", "--device", device, "--terminate-existing", APP_ID)
        print("Application launched", flush=True)
        if not mac:
            return
        deadline = time.monotonic() + 30
        receipt = Path(work) / "AgentNotch.receipt"
        while time.monotonic() < deadline:
            try:
                if receipt.exists():
                    receipt.unlink()
                device_tool("device", "copy", "from", *domain, "--source", CACHE + "receipt",
                            "--destination", str(receipt), timeout=10)
                confirmation = json.loads(receipt.read_bytes())
                if (all(confirmation.get(key) == value for key, value in expected.items())
                        and 0 <= confirmation["visible"] <= expected["agents"]):
                    print("List appeared and Keychain matched. Rows", expected["agents"], "visible", confirmation["visible"])
                    return
            except (Failure, OSError, ValueError):
                pass
            time.sleep(1)
        raise Failure("No matching on-device receipt. Check for an existing pairing or a locked device.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True, help="Paired device identifier or unique Apple product type")
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--team", help="Build and provision using this development team ID")
    source.add_argument("--app", type=Path, help="Install an existing signed iOS .app")
    source.add_argument("--installed", action="store_true", help="Relaunch the installed app without reinstalling")
    parser.add_argument("--snapshot-from", type=Path, help="Send one snapshot of this Mac using the specified Mac .app")
    args = parser.parse_args()
    device = select(device_tool("list", "devices")["devices"], args.device)
    identifier = device["identifier"]

    def installed():
        return device_tool("device", "info", "apps", "--device", identifier, "--bundle-id", APP_ID).get("apps", [])

    existing = installed()
    if not args.installed:
        app = build(args.team, device) if args.team else args.app.resolve()
        validate(app, device["hardwareProperties"]["udid"])
        device_tool("device", "install", "app", "--device", identifier, str(app), timeout=120)
        print("Installed personal build", flush=True)
        existing = installed()
    if not any(item.get("bundleIdentifier") == APP_ID for item in existing):
        raise Failure("Xcode did not confirm the installed application")
    launch_and_verify(identifier, args.snapshot_from.resolve() if args.snapshot_from else None)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except Failure as error:
        sys.exit(str(error))
    except (OSError, KeyError, ValueError, TypeError, plistlib.InvalidFileException) as error:
        sys.exit("Unexpected device or file result (" + type(error).__name__ + ")")
