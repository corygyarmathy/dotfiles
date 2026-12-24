pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.UPower

Singleton {
  id: root

  readonly property var battery: UPower.displayDevice
  readonly property bool hasBattery: battery?.ready && battery.isLaptopBattery
  readonly property int percent: Math.round((battery?.percentage ?? 0) * 100)
  readonly property bool charging: battery?.state === UPowerDeviceState.Charging
  readonly property bool full: battery?.state === UPowerDeviceState.FullyCharged || battery?.state === UPowerDeviceState.PendingCharge

  readonly property string batteryIcon: {
    if (charging || full)
      return "\u{F0084}"; // battery-charging
    if (percent < 10)
      return "\u{F0083}"; // battery-alert
    if (percent >= 95)
      return "\u{F0079}"; // battery
    return String.fromCodePoint(0xF007A + Math.floor(percent / 10) - 1); // battery-10 to battery-90
  }

  readonly property string batteryState: {
    if (full)
      return "Plugged in";
    const left = duration(charging ? battery.timeToFull : battery?.timeToEmpty ?? 0);
    if (charging)
      return left ? `Charging, ${left} until full` : "Charging";
    return left ? `${left} left` : "On battery";
  }

  // Every daemon behind this interface on this desktop offers performance, so
  // its absence means there is no daemon and the profile is only a default.
  readonly property bool hasProfiles: PowerProfiles.hasPerformanceProfile
  readonly property int profile: PowerProfiles.profile
  readonly property var profiles: [
    {
      value: PowerProfile.Performance,
      label: "Performance",
      icon: "\u{F0241}"
    },
    {
      value: PowerProfile.Balanced,
      label: "Balanced",
      icon: "\u{F04C5}"
    },
    {
      value: PowerProfile.PowerSaver,
      label: "Power saver",
      icon: "\u{F032A}"
    }
  ]
  readonly property var current: profiles.find(p => p.value === profile)

  function duration(seconds: real): string {
    if (seconds < 60)
      return "";
    const minutes = Math.round(seconds / 60);
    return `${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, "0")}`;
  }

  function use(profile: int): void {
    PowerProfiles.profile = profile;
  }
}
