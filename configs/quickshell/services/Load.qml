pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// How hard the machine is working. The limits are where the bar starts to show
// a reading.
Singleton {
  id: root

  readonly property alias cpu: cpu
  readonly property alias memory: memory
  readonly property alias swap: swap
  readonly property alias disk: disk
  readonly property alias temperature: temperature

  // Memory that is full is no problem while there is swap left to take it.
  readonly property bool memoryShort: memory.high && (swap.high || !swap.known)

  property real memoryFree: 0
  property real swapFree: 0
  property real diskFree: 0

  // Busy and total time at the last sample.
  property var lastCpu: null

  function size(bytes: real): string {
    if (bytes < 2 ** 30)
      return `${Math.round(bytes / 2 ** 20)} MB`;
    return `${(bytes / 2 ** 30).toFixed(bytes < 10 * 2 ** 30 ? 1 : 0)} GB`;
  }

  // A build takes all of the processor and heats it up, which is not a problem
  // until it goes on.
  Reading {
    id: cpu

    limit: 90
    span: 12
  }

  Reading {
    id: temperature

    limit: 90
    span: 6
  }

  Reading {
    id: memory

    limit: 90
  }

  // Lower, because swap that is filling up does not take long to run out.
  Reading {
    id: swap

    limit: 75
  }

  Reading {
    id: disk

    limit: 90
  }

  Timer {
    interval: 5000
    running: true
    repeat: true
    onTriggered: {
      stat.reload();
      meminfo.reload();
      if (sensor.path)
        sensor.reload();
    }
  }

  Timer {
    interval: 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: df.running = true
  }

  FileView {
    id: stat

    path: "/proc/stat"
    onLoaded: {
      // user nice system idle iowait irq softirq steal
      const times = text().split("\n", 1)[0].trim().split(/\s+/).slice(1, 9).map(Number);
      const total = times.reduce((a, b) => a + b, 0);
      const busy = total - times[3] - times[4];
      if (root.lastCpu && total > root.lastCpu.total)
        cpu.add(100 * (busy - root.lastCpu.busy) / (total - root.lastCpu.total));
      root.lastCpu = {
        busy,
        total
      };
    }
  }

  FileView {
    id: meminfo

    path: "/proc/meminfo"
    onLoaded: {
      const kilobytes = name => Number(text().match(new RegExp(`^${name}:\\s+(\\d+)`, "m"))?.[1]);
      const available = kilobytes("MemAvailable");
      root.memoryFree = available * 1024;
      memory.add(100 * (1 - available / kilobytes("MemTotal")));
      const swapFree = kilobytes("SwapFree");
      root.swapFree = swapFree * 1024;
      // Not a number, and so not counted, on a machine without swap.
      swap.add(100 * (1 - swapFree / kilobytes("SwapTotal")));
    }
  }

  FileView {
    id: sensor

    onLoaded: temperature.add(Number(text()) / 1000)
  }

  // Sensors are numbered in the order they were found, so look by name.
  Process {
    running: true
    command: ["sh", "-c", "for d in /sys/class/hwmon/*; do case $(cat $d/name) in coretemp | k10temp) echo $d/temp1_input ;; esac; done"]
    stdout: StdioCollector {
      onStreamFinished: sensor.path = text.trim().split("\n")[0]
    }
  }

  Process {
    id: df

    command: ["df", "--block-size=1", "--output=pcent,avail", "/"]
    stdout: StdioCollector {
      onStreamFinished: {
        const match = text.match(/(\d+)%\s+(\d+)/);
        if (!match)
          return;
        root.diskFree = Number(match[2]);
        disk.add(Number(match[1]));
      }
    }
  }
}
