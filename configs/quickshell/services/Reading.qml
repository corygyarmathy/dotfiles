import QtQuick

// One measurement, and whether it has been too high for long enough to matter.
QtObject {
  id: root

  // Where it starts to be a problem.
  required property int limit
  // How many samples in a row to average, so that a short burst is not a
  // problem.
  property int span: 1

  property int value: 0
  property int average: 0
  property bool known: false
  property bool high: false
  property var samples: []

  function add(sample: real): void {
    if (!isFinite(sample))
      return;
    value = Math.round(sample);
    known = true;
    samples = [...samples, sample].slice(-span);
    average = Math.round(samples.reduce((a, b) => a + b, 0) / samples.length);
    // It ends a little lower than it starts, or a reading at the limit would
    // come and go.
    high = samples.length === span && average >= (high ? limit - 5 : limit);
  }
}
