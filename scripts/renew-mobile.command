#!/usr/bin/python3 -I
"""Renew a personal build, or explicitly add a device to the same Personal Team."""
import argparse
import datetime
import importlib.util
import os
from pathlib import Path
import plistlib
import re
import sys
import tempfile
import uuid

spec = importlib.util.spec_from_file_location("installer", Path(__file__).with_name("install-mobile.py"))
api = importlib.util.module_from_spec(spec)
spec.loader.exec_module(api)


def is_russian():
    if "AGENT_NOTCH_LANG" in os.environ:
        return os.environ["AGENT_NOTCH_LANG"].lower().startswith("ru")
    try:
        languages = api.run(["/usr/bin/defaults", "read", "-g", "AppleLanguages"], "System language")
        first = re.search(rb'"?([a-zA-Z]{2,3})(?:[-_"]|\s|,)', languages)
        if first:
            return first[1].lower() == b"ru"
    except (api.Failure, OSError):
        pass
    return os.environ.get("LANG", "").lower().startswith("ru")


def local_date(expires):
    return expires.replace(tzinfo=datetime.timezone.utc).astimezone().strftime("%Y-%m-%d %H:%M")


def profiles():
    directory = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    for path in directory.glob("*.mobileprovision"):
        try:
            if path.is_symlink() or not path.is_file() or path.stat().st_size > 2_000_000:
                continue
            if api.APP_ID.encode() not in path.read_bytes():
                continue
            data = api.run(["/usr/bin/security", "cms", "-D", "-i", str(path)], "Personal profile")
            yield plistlib.loads(data)
        except (api.Failure, ValueError, OSError, plistlib.InvalidFileException):
            continue


def paired(row):
    hw = row.get("hardwareProperties", {})
    return (row.get("connectionProperties", {}).get("pairingState") == "paired"
            and hw.get("deviceType") in ("iPhone", "iPad")
            and hw.get("platform") == "iOS" and hw.get("reality") == "physical")


def choices(devices, saved, *, adding=False, signed=False):
    # Expired profiles still identify the original team. Fresh signatures and
    # expiry dates are checked separately before installation.
    records = {}
    for p in saved:
        teams = p.get("TeamIdentifier", [])
        expiry = p.get("ExpirationDate")
        ent = p.get("Entitlements", {})
        if (len(teams) != 1 or not re.fullmatch(r"[A-Z0-9]{10}", teams[0]) or p.get("TimeToLive") != 7
                or ent.get("get-task-allow") is not True or not isinstance(expiry, datetime.datetime)):
            continue
        team = teams[0]
        bundle = ent.get("application-identifier")
        if bundle not in (team + "." + api.APP_ID, team + "." + api.APP_ID + ".widget"):
            continue
        for udid in p.get("ProvisionedDevices", []):
            dates = records.setdefault(udid, {}).setdefault(team, {})
            dates[bundle] = max(dates.get(bundle, expiry), expiry)

    if adding:
        # A new phone has no profiles of its own. Both targets must already
        # cover a common device and every matching profile must agree on team.
        owners = {key for teams in records.values() for key in teams}
        if len(owners) != 1:
            return []
        owner, = owners
        if not any(len(teams[owner]) == 2 for teams in records.values()):
            return []

    aliases = []
    for row in devices:
        hw = row.get("hardwareProperties", {})
        aliases.extend(str(value).casefold() for value in (row.get("identifier"), hw.get("serialNumber"),
                       hw.get("udid"), row.get("deviceProperties", {}).get("name")) if value)

    result = []
    for row in devices:
        hw = row.get("hardwareProperties", {})
        raw = row.get("identifier", "")
        uid = hw.get("udid", "")
        if (not paired(row)
                or not re.fullmatch(r"[0-9A-Fa-f-]{15,42}", uid)
                or aliases.count(raw.casefold()) != 1 or aliases.count(uid.casefold()) != 1):
            continue
        try:
            if str(uuid.UUID(raw)) != raw.lower():
                continue
        except ValueError:
            continue
        if adding and not signed:
            result.append((row, owner, None))
            continue
        teams = records.get(uid, {})
        if len(teams) == 1:
            team, dates = next(iter(teams.items()))
            if len(dates) == 2:
                result.append((row, team, min(dates.values())))
    return result


def inventory(devices=None, *, adding=False, signed=False):
    if devices is None:
        devices = api.device_tool("list", "devices")["devices"]
    return choices(devices, profiles(), adding=adding, signed=signed)


def preflight(device, *, adding=False):
    target = ("--device", device["identifier"])
    if device["deviceProperties"].get("developerModeStatus") != "enabled":
        raise api.Failure("Enable Developer Mode on the selected device.")
    if api.device_tool("device", "info", "lockState", *target).get("passcodeRequired") is not False:
        raise api.Failure("Unlock the selected device and try again.")
    apps = api.device_tool("device", "info", "apps", *target, "--bundle-id", api.APP_ID).get("apps")
    if not isinstance(apps, list):
        raise api.Failure("Could not check installed apps. Try again in Xcode.")
    if adding:
        if apps:
            raise api.Failure("Agent Notch is already installed. Use renew-mobile.command for a personal build.")
        return
    if len(apps) != 1 or apps[0].get("bundleIdentifier") != api.APP_ID or apps[0].get("builtByDeveloper") is not True:
        raise api.Failure("No personal installation to refresh. See Mobile/README.md.")


def confirmed(device, team, *, adding=False, signed=False):
    uid = device["hardwareProperties"]["udid"]
    target = device["identifier"]
    matching = [d for d, t, _ in inventory(adding=adding, signed=signed) if t == team and d["identifier"] == target
                and d["hardwareProperties"]["udid"] == uid]
    if len(matching) != 1:
        raise api.Failure("The selected device or team changed. Nothing was installed.")
    return matching[0]


def replace(device, team, *, adding=False):
    if adding:
        device = confirmed(device, team, adding=True)
    preflight(device, adding=adding)
    with tempfile.TemporaryDirectory(prefix="notch-mobile-") as directory:
        app = api.build(team, device, derived_data=Path(directory), register=adding)
        return install(device, team, app, adding=adding)


def install(device, team, app, *, adding=False):
    uid = device["hardwareProperties"]["udid"]
    expiry = api.validate(app, uid, expected_team=team)
    # Even on the first install, require profiles for this particular device.
    selected = confirmed(device, team, adding=adding, signed=True)
    target = selected["identifier"]
    preflight(selected, adding=adding)
    api.device_tool("device", "install", "app", "--device", target, str(app), timeout=120)
    preflight(selected)
    api.launch_and_verify(target)
    return expiry


def main(args):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="List candidates using local Xcode data only")
    parser.add_argument("--add", action="store_true", help="First installation on another paired device")
    opt = parser.parse_args(args)
    ru = is_russian()
    def tr(en, russian):
        return russian if ru else en

    devices = api.device_tool("list", "devices")["devices"]
    if not any(paired(row) for row in devices):
        raise api.Failure(tr("Connect an iPhone or iPad and pair it in Xcode → Window → Devices and Simulators.",
                             "Подключите iPhone или iPad и подтвердите сопряжение в Xcode → Window → Devices and Simulators."))
    candidates = inventory(devices, adding=opt.add)
    if not candidates:
        raise api.Failure(tr("Could not match an app and widget profile to a single team. See Mobile/README.md.",
                             "Нет пары профилей для одной команды. См. Mobile/README.ru.md."))
    identifiers = [row["hardwareProperties"]["udid"].upper() for row, _, _ in candidates]
    # A phone without a profile can have the same model and short suffix.
    # Its owner still compares the printed code with the full UDID in Xcode.
    known = [(d.get("hardwareProperties", {}).get("udid") or "").upper() for d in devices]
    size = next((n for n in range(6, 13, 2)
                 if all(sum(other.endswith(uid[-n:]) for other in known) == 1 for uid in identifiers)), None)
    if not size:
        raise api.Failure("Ambiguous identifiers. Select the destination in Xcode.")
    if opt.add:
        print(tr("Agent Notch · Paired devices · First installation only",
                 "Agent Notch · Сопряжённые устройства · Только первая установка"))
    else:
        print(tr("Agent Notch · Local Xcode profiles · Expires at",
                 "Agent Notch · Профили Xcode на этом Mac · Срок действия"))
    for number, (row, _, expires) in enumerate(candidates, 1):
        hw = row["hardwareProperties"]
        model = hw.get("marketingName") or hw["deviceType"]
        if not model.isprintable() or len(model) > 60:
            model = hw["deviceType"]
        details = f"   ·   {local_date(expires)}" if expires else ""
        if row["connectionProperties"].get("tunnelState") == "unavailable":
            details += tr("   ·   Unavailable", "   ·   Нет связи")
        print(f"{number}   {model}   ·   UDID …{identifiers[number-1][-size:]}{details}")
    if opt.check:
        return
    print(tr("Check the UDID in Xcode → Window → Devices and Simulators. Keep the device unlocked.",
             "Сверьте UDID в Xcode → Window → Devices and Simulators. Оставьте устройство разблокированным."))
    if opt.add:
        print(tr("Xcode may register this device with Apple using your existing Agent Notch Personal Team.",
                 "Xcode сможет зарегистрировать устройство в Apple для той же Personal Team, что и у Agent Notch."))
        print(tr("An existing installation will stop the process.", "Если приложение уже есть, установка отменится."))
    print(tr("Xcode will build, install and open the app from this checkout. No snapshot will be sent.",
             "Xcode соберёт приложение из этой папки, установит и откроет его. Новый снимок не передаётся."))
    text = input(tr("Device number to install, or Return to cancel  ", "Номер устройства для установки. Enter — отмена  ")).strip()
    if not text:
        return
    if text not in {str(n+1) for n in range(len(candidates))}:
        raise api.Failure(tr("No such device.", "Такого устройства нет."))
    device, team, previous = candidates[int(text)-1]
    print(tr("Checking the device and signing both targets…", "Проверяю устройство и подписываю приложение с виджетом…"),
          flush=True)
    expiry = replace(device, team, adding=opt.add)
    print(tr("Installed and launched. Signed until", "Приложение установлено и запущено. Подпись до"), local_date(expiry))
    if opt.add:
        print(tr("For a one-time snapshot on the Mac, open Agent Notch → Settings → Connection → iPhone & iPad → Set Up…",
                 "Для разового снимка на Mac откройте Agent Notch → Настройки → Подключение → iPhone и iPad → Настроить…"))
    if previous is not None and expiry <= previous:
        print(tr("Xcode reused an existing profile. Check the date above.",
                 "Xcode использовал существующий профиль. Проверьте дату выше."))


if __name__ == "__main__":
    os.umask(0o077)
    os.environ["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    try:
        main(sys.argv[1:])
    except api.Failure as error:
        message = str(error)
        if is_russian():
            hints = {
                "Enable Developer Mode": "Включите режим разработчика на выбранном устройстве.",
                "Unlock the selected": "Разблокируйте выбранное устройство и повторите попытку.",
                "Could not check installed": "Не удалось получить список приложений. Проверьте устройство в Xcode.",
                "device info lockState": "Нет связи. Разблокируйте устройство и подключите его к Mac по USB или по сети Xcode.",
                "device info apps": "Проверьте подключение и доступ к устройству в Xcode.",
                "device process launch": "Xcode не смог открыть приложение. Проверьте доверие к своему профилю на устройстве.",
                "Agent Notch is already": "Agent Notch уже установлен. Для продления личной подписи откройте renew-mobile.command.",
                "No personal installation": "На устройстве нет личной сборки. См. Mobile/README.ru.md.",
                "The selected device": "Устройство или команда разработчика изменились. Установка отменена.",
                "Personal build": "Xcode не смог собрать приложение. Проверьте подпись и подключение устройства.",
                "Ambiguous identifiers": "Идентификаторы совпадают. Выберите устройство в Xcode.",
            }
            message = next((hint for key, hint in hints.items() if message.startswith(key)), message)
        sys.exit(message)
    except (KeyboardInterrupt, EOFError):
        sys.exit(1)
    except (OSError, KeyError, ValueError, TypeError, plistlib.InvalidFileException):
        sys.exit("Unexpected response from Xcode. See Mobile/README.md.")
