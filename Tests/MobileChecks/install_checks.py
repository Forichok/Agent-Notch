import importlib.util
import importlib.machinery
import datetime
import io
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("installer", Path(__file__).resolve().parents[2] / "scripts/install-mobile.py")
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


def load_renewal():
    command = Path(installer.__file__).with_name("renew-mobile.command")
    loader = importlib.machinery.SourceFileLoader("renewal", str(command))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


class InstallTests(unittest.TestCase):
    def test_select_unambiguous_paired_hardware(self):
        def device(identifier, paired=True):
            return {"connectionProperties": {"pairingState": "paired" if paired else "unpaired"},
                    "hardwareProperties": {"platform": "iOS", "productType": "iPhone1,1", "udid": identifier + "0"},
                    "identifier": identifier}

        first, second = device("a"), device("b")
        self.assertEqual(installer.select([first, device("c", False)], "iPhone1,1"), first)
        self.assertEqual(installer.select([first, second], "b0"), second)
        with self.assertRaises(installer.Failure):
            installer.select([first, second], "iPhone1,1")
        with self.assertRaises(installer.Failure):
            installer.select([device("b", False)], "b")

    def test_no_extra_computers(self):
        with self.assertRaises(installer.Failure):
            installer.results({"version": 1, "hosts": [{"agents": []}, {"agents": []}]})

    def test_private_transfer_and_receipt(self):
        calls = []
        expected = {"version": 1, "generatedAt": 777, "agents": 3, "computers": 1}

        def mock_tool(*args, **kwargs):
            calls.append(args[:3])
            self.assertEqual(args[args.index("--device") + 1], "the-device")
            if args[1] == "copy":
                self.assertEqual(args[args.index("--domain-type") + 1], "appDataContainer")
                self.assertEqual(args[args.index("--domain-identifier") + 1], installer.APP_ID)
                if args[2] == "from":
                    destination = args[args.index("--destination") + 1]
                    Path(destination).write_text(json.dumps({**expected, "visible": 2}))
                else:
                    self.assertTrue(args[-1].endswith("AgentNotch.snapshot"))

        with patch.object(installer, "device_tool", mock_tool), \
             patch.object(installer, "export", return_value=(Path("mock"), expected)):
            installer.launch_and_verify("the-device", "Mac")
        self.assertEqual(calls, [("device", "copy", "to"), ("device", "process", "launch"),
                                 ("device", "copy", "from")])

    def test_no_silent_transfer(self):
        with patch.object(installer, "device_tool") as device, patch.object(installer, "export") as export:
            installer.launch_and_verify("the-device")
            self.assertEqual(device.call_count, 1)
            export.assert_not_called()


class RenewalTests(unittest.TestCase):
    udid = "01234567-00000000AB000123"
    identifier = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
    team = "ABCD123456"
    before = datetime.datetime(2025, 6, 1)

    @classmethod
    def setUpClass(cls):
        cls.renew = load_renewal()

    def hardware(self):
        return {"identifier": self.identifier, "connectionProperties": {"pairingState": "paired"},
                "deviceProperties": {"developerModeStatus": "enabled"},
                "hardwareProperties": {"deviceType": "iPhone", "platform": "iOS", "reality": "physical",
                                       "udid": self.udid, "productType": "iPhone14,2"}}

    def profiles(self, team=None):
        name = team or self.team
        return [{"TeamIdentifier": [name], "ProvisionedDevices": [self.udid], "TimeToLive": 7,
                 "ExpirationDate": self.before + datetime.timedelta(hours=i),
                 "Entitlements": {"get-task-allow": True, "application-identifier": name + "." + bundle}}
                for i, bundle in enumerate((installer.APP_ID, installer.APP_ID + ".widget"))]

    def other_device(self):
        device = self.hardware()
        device["identifier"] = "CCCCAAAA-1111-2222-3333-444455556666"
        device["hardwareProperties"]["udid"] = "87654321-00000000CB000123"
        return device

    def test_second_device_requires_one_unambiguous_pair_of_personal_profiles(self):
        d = self.other_device()
        choose = self.renew.choices
        self.assertEqual(choose([d], self.profiles()), [])
        self.assertEqual(choose([d], self.profiles(), adding=True), [(d, self.team, None)])
        for saved in ([], self.profiles()[:1], self.profiles()+self.profiles("BEEF001122")[:1]):
            self.assertEqual(choose([d], saved, adding=True), [])
        split = self.profiles()
        split[1]["ProvisionedDevices"] = [d["hardwareProperties"]["udid"]]
        self.assertEqual(choose([d], split, adding=True), [])
        for field in ("reality", "deviceType", "platform"):
            other = self.other_device()
            other["hardwareProperties"][field] = "unknown"
            self.assertEqual(choose([other], self.profiles(), adding=True), [])

    def test_addition_requires_a_deliberate_choice(self):
        r = self.renew
        other = self.other_device()
        other["connectionProperties"]["tunnelState"] = "unavailable"
        devices = {"devices": [self.hardware(), other]}
        with patch.object(r.api, "device_tool", return_value=devices) as calls, \
             patch.object(r, "profiles", return_value=self.profiles()), \
             patch.object(r, "is_russian", return_value=True), \
             patch.object(r, "replace", return_value=self.before) as sign, \
             patch("builtins.input", return_value="") as answer, \
             patch("sys.stdout", new_callable=io.StringIO) as out:
            r.main(["--add", "--check"])
            answer.assert_not_called()
            self.assertEqual(calls.call_args.args, ("list", "devices"))
            self.assertIn("…CB000123", out.getvalue())
            self.assertIn("Нет связи", out.getvalue())
            self.assertNotIn(self.team, out.getvalue())
            self.assertNotIn(self.udid, out.getvalue())
            r.main(["--add"])
            sign.assert_not_called()
            answer.return_value = "2"
            r.main(["--add"])
            sign.assert_called_once_with(other, self.team, adding=True)

    def test_device_pairing_help_does_not_blame_a_valid_team(self):
        r = self.renew
        other = self.other_device()
        other["connectionProperties"]["pairingState"] = "unpaired"
        for devices in ([], [other]):
            with patch.object(r.api, "device_tool", return_value={"devices": devices}), \
                 patch.object(r, "profiles", return_value=self.profiles()), \
                 patch.object(r, "is_russian", return_value=True), \
                 self.assertRaisesRegex(r.api.Failure, "сопряжение"):
                r.main(["--add", "--check"])

    def test_addition_stops_if_another_team_appears_during_signing(self):
        r, d = self.renew, self.other_device()
        pair = self.profiles()
        for p in pair:
            p["ProvisionedDevices"].append(d["hardwareProperties"]["udid"])
        conflict = pair + self.profiles("BEEF001122")
        for signed in (self.profiles(), conflict, pair):
            with patch.object(r.api, "device_tool", return_value={"devices": [d]}) as tool, \
                 patch.object(r, "profiles", side_effect=[self.profiles(), signed]), \
                 patch.object(r, "preflight"), patch.object(r.api, "build", return_value=Path("signed.app")), \
                 patch.object(r.api, "validate", return_value=self.before), \
                 patch.object(r.api, "launch_and_verify") as launch:
                if signed is pair:
                    r.replace(d, self.team, adding=True)
                    launch.assert_called_once_with(d["identifier"])
                else:
                    with self.assertRaises(r.api.Failure):
                        r.replace(d, self.team, adding=True)
                    launch.assert_not_called()
                    self.assertFalse(any(c.args[:2]==("device", "install") for c in tool.call_args_list))

    def test_addition_skips_locked_ambiguous_and_occupied_devices(self):
        r, d = self.renew, self.other_device()
        approved = [(d, self.team, None)]
        for matches, lock, info in (([], False, {"apps": []}), (approved, True, {"apps": []}),
                                    (approved, False, {}), (approved, False, {"apps": [
                                        {"bundleIdentifier": installer.APP_ID, "builtByDeveloper": True}]})):
            with patch.object(r, "inventory", return_value=matches), \
                 patch.object(r.api, "device_tool", side_effect=[{"passcodeRequired": lock}, info]), \
                 patch.object(r.api, "build") as build, self.assertRaises(r.api.Failure):
                r.replace(d, self.team, adding=True)
            build.assert_not_called()

    def test_addition_checks_both_before_and_after_signing_and_never_sends_a_snapshot(self):
        r, d = self.renew, self.other_device()
        target = d["identifier"]
        added = {"apps": [{"bundleIdentifier": installer.APP_ID, "builtByDeveloper": True}]}
        empty, opened = {"apps": []}, {"passcodeRequired": False}
        for during in [empty, added]:
            with patch.object(r, "inventory", return_value=[(d, self.team, self.before)]), \
                 patch.object(r.api, "build", return_value=Path("signed.app")) as build, \
                 patch.object(r.api, "validate", return_value=self.before) as check, \
                 patch.object(r.api, "device_tool", side_effect=[
                     opened, empty, opened, during, {}, opened, added]) as tool, \
                 patch.object(r.api, "launch_and_verify") as launch:
                if during is added:
                    with self.assertRaises(r.api.Failure):
                        r.replace(d, self.team, adding=True)
                    launch.assert_not_called()
                    self.assertFalse(any(c.args[:2]==("device", "install") for c in tool.call_args_list))
                else:
                    self.assertEqual(r.replace(d, self.team, adding=True), self.before)
                    self.assertTrue(build.call_args.kwargs["register"])
                    check.assert_called_once_with(Path("signed.app"), d["hardwareProperties"]["udid"],
                                                  expected_team=self.team)
                    tool.assert_any_call("device", "install", "app", "--device", target, "signed.app", timeout=120)
                    launch.assert_called_once_with(target)

    def test_exact_profiles_and_expired_identity(self):
        options = self.renew.choices
        d = self.hardware()
        self.assertEqual(options([d], self.profiles()), [(d, self.team, self.before)])
        self.assertEqual(options([d], self.profiles()[:1]), [])
        self.assertEqual(options([d], self.profiles() + self.profiles("BEEF001122")), [])
        for mismatch in ({"TimeToLive": 30}, {"ProvisionedDevices": ["other"]}, {"Entitlements": {}}):
            profiles = self.profiles()
            profiles[0].update(mismatch)
            self.assertEqual(options([d], profiles), [])
        other = self.hardware()
        other["identifier"] = "BBBBAAAA-1111-2222-3333-444455556666"
        other["deviceProperties"]["name"] = self.identifier.lower()
        self.assertEqual(options([d, other], self.profiles()), [])

    def test_never_auto_install(self):
        r = self.renew
        with patch.object(r.api, "device_tool", return_value={"devices": [self.hardware()]}), \
                patch.object(r, "profiles", return_value=self.profiles()), \
                patch.object(r, "replace", return_value=self.before) as install, patch("builtins.input", return_value="") as answer:
            r.main(["--check"])
            answer.assert_not_called()
            r.main([])
            install.assert_not_called()
            answer.return_value = "1"
            r.main([])
            install.assert_called_once_with(self.hardware(), self.team, adding=False)

    def test_device_without_a_profile_can_still_share_a_suffix(self):
        r = self.renew
        other = self.hardware()
        other["identifier"] = "CCCCAAAA-1111-2222-3333-444455556666"
        other["hardwareProperties"]["udid"] = "87654321-00000000CB000123"
        inventory = {"devices": [self.hardware(), other]}
        with patch.object(r.api, "device_tool", return_value=inventory), \
                patch.object(r, "profiles", return_value=self.profiles()), \
                patch("sys.stdout", new_callable=io.StringIO) as output:
            r.main(["--check"])
            self.assertIn("…AB000123", output.getvalue())
            self.assertNotIn("…CB000123", output.getvalue())

    def test_only_existing_development_installation(self):
        r = self.renew
        d = self.hardware()
        for locked, apps in ((True, []), (False, []),
                             (False, [{"bundleIdentifier": installer.APP_ID, "builtByDeveloper": False}])):
            with patch.object(r.api, "device_tool", side_effect=[{"passcodeRequired": locked}, {"apps": apps}]), \
                    patch.object(r.api, "build") as build, self.assertRaises(r.api.Failure):
                r.replace(d, self.team)
            build.assert_not_called()

    def test_renewal_uses_private_output_and_no_registration(self):
        with patch.object(installer, "run") as run:
            installer.build(self.team, self.hardware(), derived_data=Path("/example/unique"), register=False)
            command = run.call_args.args[0]
            self.assertNotIn("-allowProvisioningDeviceRegistration", command)
            self.assertEqual(command[command.index("-derivedDataPath") + 1], "/example/unique")
            installer.build(self.team, self.hardware())
            self.assertIn("-allowProvisioningDeviceRegistration", run.call_args.args[0])

    def test_validate_checks_team_of_both_targets_and_earliest_expiry(self):
        with tempfile.TemporaryDirectory() as work:
            app = Path(work) / "AgentNotch.app"
            widget = app / "PlugIns/AgentNotchWidget.appex"
            widget.mkdir(parents=True)
            key = self.team + ".shared"
            profiles = self.profiles()
            future = datetime.datetime.utcnow().replace(microsecond=0) + datetime.timedelta(days=3)
            for i, target in enumerate([app, widget]):
                bundle = installer.APP_ID + (".widget" if i else "")
                info = {"CFBundleIdentifier": bundle, "MobileKeychainGroup": key}
                (target / "Info.plist").write_bytes(plistlib.dumps(info))
                profiles[i]["ExpirationDate"] = future + datetime.timedelta(hours=1-i)

            def sign(args, label):
                profile = profiles[int(str(widget) in args[-1])]
                if label == "Development profile check":
                    return plistlib.dumps(profile)
                return plistlib.dumps({**profile["Entitlements"], "keychain-access-groups": [key]})

            with patch.object(installer, "run", sign):
                self.assertEqual(installer.validate(app, self.udid, self.team), future)
                with self.assertRaises(installer.Failure):
                    installer.validate(app, self.udid, "BEEF001122")
                profiles[1]["TeamIdentifier"] = ["BEEF001122"]
                with self.assertRaises(installer.Failure):
                    installer.validate(app, self.udid, self.team)
                profiles[1]["TeamIdentifier"] = [self.team]
                profiles[1]["ExpirationDate"] = self.before
                with self.assertRaises(installer.Failure):
                    installer.validate(app, self.udid, self.team)

    def test_guard_during_build_and_no_export(self):
        r = self.renew
        d = self.hardware()
        selected = [(d, self.team, self.before)]
        for after in (selected, []):
            with patch.object(r, "inventory", return_value=after), patch.object(r, "preflight"), \
                    patch.object(r.api, "build", return_value=Path("signed.app")), \
                    patch.object(r.api, "validate", return_value=self.before), \
                    patch.object(r.api, "device_tool") as device, \
                    patch.object(r.api, "launch_and_verify") as launch:
                if after:
                    r.replace(d, self.team)
                    device.assert_called_once_with("device", "install", "app", "--device", self.identifier,
                                                   "signed.app", timeout=120)
                    launch.assert_called_once_with(self.identifier)
                else:
                    with self.assertRaises(r.api.Failure):
                        r.replace(d, self.team)
                    launch.assert_not_called()
                    device.assert_not_called()


if __name__ == "__main__":
    unittest.main(buffer=True)
