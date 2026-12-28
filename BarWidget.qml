import QtQuick
import QtQuick.Controls
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Picture controls for the whole screen. The numbers live in this widget's
// shell.json entry; picture-apply bakes them into a Hyprland screen shader.
// Hyprland drops the shader on every config reload (a theme switch, an edit
// to hyprland.lua), so it is put back whenever one is announced.
BarWidget {
  id: root
  moduleName: "john.picture"

  // `omarchy agent look` renders the widget off-screen; it must not touch
  // the real picture.
  readonly property bool previewMode: moduleName === "preview"

  readonly property color foreground: bar ? bar.foreground : Commons.Color.popups.text
  readonly property color dim: Qt.darker(foreground, 1.4)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string applyPath: Qt.resolvedUrl("picture-apply").toString().replace(/^file:\/\//, "")

  property bool opened: false
  property bool pictureEnabled: true
  property real brightness: 1
  property real contrast: 1
  property real saturation: 1
  property real gamma: 1
  property real warmth: 0
  property real tint: 0
  property real red: 1
  property real green: 1
  property real blue: 1

  // name -> [minimum, maximum, neutral], in the order picture-apply takes them.
  readonly property var controls: ({
    brightness: [0.5, 1.5, 1], contrast: [0.5, 1.5, 1], saturation: [0, 2, 1], gamma: [0.5, 1.5, 1],
    warmth: [-1, 1, 0], tint: [-1, 1, 0], red: [0.5, 1.5, 1], green: [0.5, 1.5, 1], blue: [0.5, 1.5, 1]
  })
  readonly property var controlNames: ["brightness", "contrast", "saturation", "gamma", "warmth", "tint", "red", "green", "blue"]

  // [{ name: "Movie", values: { brightness: 1, ..., blue: 1 } }], saved in
  // this widget's shell.json entry alongside the live values.
  property var presets: []
  readonly property int maxPresets: 24
  readonly property int maxPresetName: 40
  // The preset the sliders currently equal, or -1.
  readonly property int activePreset: {
    for (var i = 0; i < presets.length; i++) if (matchesCurrent(presets[i].values)) return i
    return -1
  }
  // The preset loaded once at login, by name; "" keeps whatever was last used.
  property string defaultPreset: ""
  // True from the moment this turns out to be the first start since login
  // until the startup picture has been loaded.
  property bool startupPending: false

  // The row whose delete button is armed.
  property int deletingPreset: -1
  // What the text prompt is for while it is up: { kind: "add", values: {…} },
  // { kind: "rename", name: "<current name>" } or { kind: "time", index: <slot> }.
  property var pendingName: null

  // Which sections are folded away: { picture: true, ... }.
  property var collapsed: ({ schedule: true })

  // ---- Schedule: up to three presets, each with the time of day its
  // transition starts. [{ time: "20:30", preset: "Evening" }]
  property bool scheduleEnabled: false
  property var scheduleSlots: []
  readonly property int maxSlots: 3
  // How long a scheduled change takes: 0-120 of `transitionUnit`.
  property int transitionAmount: 30
  property string transitionUnit: "seconds"
  readonly property real transitionMs: transitionAmount * (transitionUnit === "minutes" ? 60000 : 1000)
  // The scheduled change last carried out (or overridden by hand), as
  // "<date> <time> <preset>". Saved, so a shell restart neither repeats it
  // nor misses one that came due while the machine was off.
  property string scheduleStamp: ""
  // The change under way: { from: {…}, to: {…}, startMs, durationMs, stamp }.
  property var transition: null
  // What the schedule will do next, for the section header.
  property string scheduleSummary: ""

  readonly property bool modified: brightness !== 1 || contrast !== 1 || saturation !== 1 || gamma !== 1
    || warmth !== 0 || tint !== 0 || red !== 1 || green !== 1 || blue !== 1
  readonly property bool anyDragging: brightnessRow.dragging || contrastRow.dragging || saturationRow.dragging
    || gammaRow.dragging || warmthRow.dragging || tintRow.dragging || redRow.dragging || greenRow.dragging
    || blueRow.dragging || transitionSlider.dragging

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function open() { opened = true }
  function close() { opened = false; deletingPreset = -1 }
  function toggle() { opened = !opened }

  function snap(value, lo, hi, step) {
    var n = Number(value)
    if (!isFinite(n)) n = lo
    var snapped = Math.round(Math.max(lo, Math.min(hi, n)) / step) * step
    return Math.abs(snapped) < 0.0001 ? 0 : Number(snapped.toFixed(3))
  }

  // ---- Settings

  function loadSettings() {
    if (anyDragging) return
    pictureEnabled = setting("enabled", true) !== false
    for (var i = 0; i < controlNames.length; i++) {
      var name = controlNames[i]
      var range = controls[name]
      root[name] = snap(setting(name, range[2]), range[0], range[1], 0.01)
    }
    var saved = cleanPresets(setting("presets", []))
    if (JSON.stringify(saved) !== JSON.stringify(presets)) presets = saved
    var wanted = cleanName(setting("defaultPreset", ""))
    defaultPreset = presetIndex(wanted) !== -1 ? wanted : ""
    var folded = setting("collapsed", ({}))
    collapsed = { picture: folded.picture === true, color: folded.color === true, presets: folded.presets === true,
      schedule: folded.schedule !== false }

    var plan = setting("schedule", ({})) || ({})
    scheduleEnabled = plan.enabled === true
    transitionUnit = plan.unit === "minutes" ? "minutes" : "seconds"
    transitionAmount = Math.round(snap(plan.transition === undefined ? 30 : plan.transition, 0, 120, 1))
    var slots = cleanSlots(plan.slots)
    if (JSON.stringify(slots) !== JSON.stringify(scheduleSlots)) scheduleSlots = slots
    scheduleStamp = String(setting("scheduleStamp", "") || "").substring(0, 120)
    scheduleTick()
  }

  // Slots with a valid time and a preset that exists, earliest first.
  function cleanSlots(raw) {
    var list = []
    if (!raw || typeof raw.length !== "number") return list
    for (var i = 0; i < raw.length && list.length < maxSlots; i++) {
      var item = raw[i]
      if (!item || typeof item !== "object") continue
      var time = parseTime(item.time)
      var name = cleanName(item.preset)
      if (time === "" || presetIndex(name) === -1) continue
      list.push({ time: time, preset: name })
    }
    list.sort(function(a, b) { return a.time < b.time ? -1 : a.time > b.time ? 1 : 0 })
    return list
  }

  // "20:30" from what a person types: 20:30, 2030, 8:30pm, 8 pm, 7. "" if not a time.
  function parseTime(value) {
    var match = /^\s*(\d{1,2})\s*[:.h]?\s*(\d{2})?\s*(am|pm|a|p)?\s*$/i.exec(String(value === undefined || value === null ? "" : value))
    if (!match) return ""
    var hour = Number(match[1])
    var minute = match[2] === undefined ? 0 : Number(match[2])
    var half = match[3] ? match[3].toLowerCase().charAt(0) : ""
    if (half !== "") {
      if (hour < 1 || hour > 12) return ""
      hour = hour % 12 + (half === "p" ? 12 : 0)
    }
    if (hour > 23 || minute > 59) return ""
    return (hour < 10 ? "0" : "") + hour + ":" + (minute < 10 ? "0" : "") + minute
  }

  // shell.json is hand-editable: keep only well-formed presets, with values
  // snapped into range and names that are short, plain and unique.
  function cleanPresets(raw) {
    var list = []
    var seen = {}
    if (!raw || typeof raw.length !== "number") return list
    for (var i = 0; i < raw.length && list.length < maxPresets; i++) {
      var item = raw[i]
      if (!item || typeof item !== "object") continue
      var name = cleanName(item.name)
      if (name === "" || seen[name]) continue
      seen[name] = true
      var values = {}
      for (var j = 0; j < controlNames.length; j++) {
        var key = controlNames[j]
        var range = controls[key]
        var given = item.values ? item.values[key] : undefined
        values[key] = snap(given === undefined || given === null ? range[2] : given, range[0], range[1], 0.01)
      }
      list.push({ name: name, values: values })
    }
    return list
  }

  function cleanName(value) {
    return String(value === undefined || value === null ? "" : value)
      .replace(/[\x00-\x1f\x7f]/g, " ").replace(/\s+/g, " ").trim().substring(0, maxPresetName)
  }

  function persist() {
    var entry = { id: root.moduleName }
    for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
    entry.enabled = pictureEnabled
    for (var i = 0; i < controlNames.length; i++) entry[controlNames[i]] = root[controlNames[i]]
    entry.presets = presets
    entry.defaultPreset = defaultPreset
    entry.collapsed = collapsed
    entry.schedule = { enabled: scheduleEnabled, transition: transitionAmount, unit: transitionUnit, slots: scheduleSlots }
    entry.scheduleStamp = scheduleStamp
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  // The shell hands over the saved entry after the widget exists; an empty
  // one means "not yet", and applying it would flash the neutral picture.
  function settingsArrived() {
    for (var key in root.settings) return true
    return false
  }

  onSettingsChanged: if (settingsArrived()) { loadSettings(); apply(); applyStartup() }
  Component.onCompleted: {
    if (settingsArrived()) { loadSettings(); apply() }
    if (!previewMode) startupCheck.running = true
  }

  // ---- Startup

  // Once per login: the schedule's current preset when the schedule is on,
  // otherwise the default preset, otherwise the picture as it was left.
  function applyStartup() {
    if (!startupPending || !settingsArrived()) return
    startupPending = false
    if (scheduleEnabled && scheduleSlots.length > 0) {
      var due = currentSlot(new Date())
      var scheduled = due ? presetIndex(due.slot.preset) : -1
      // A fade that is still inside its window is already under way.
      if (scheduled !== -1 && !transition) finishTransition(presets[scheduled].values, due.stamp)
      return
    }
    var index = presetIndex(defaultPreset)
    if (defaultPreset !== "" && index !== -1) applyPreset(index)
  }

  // "" (last used), then each preset in turn.
  function cycleDefaultPreset(step) {
    var names = [""]
    for (var i = 0; i < presets.length; i++) names.push(presets[i].name)
    var at = Math.max(0, names.indexOf(defaultPreset))
    defaultPreset = names[((at + step) % names.length + names.length) % names.length]
    persist()
  }

  Process {
    // The marker sits in the login session's runtime directory, so a shell
    // restart is not a startup. noclobber makes one of several bars win.
    id: startupCheck
    command: ["bash", "-c", "set -o noclobber; : 2>/dev/null > \"${XDG_RUNTIME_DIR:-/tmp}/omarchy-picture-started\" && echo first"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (String(text || "").trim() !== "first") return
        root.startupPending = true
        root.applyStartup()
      }
    }
  }

  // ---- Applying

  property var queuedCommand: null

  // `override` swaps in one control's value without storing it.
  function commandFor(overrideName, overrideValue) {
    if (!pictureEnabled) return [applyPath, "off"]
    var command = [applyPath]
    for (var i = 0; i < controlNames.length; i++) {
      var name = controlNames[i]
      command.push(Number(name === overrideName ? overrideValue : root[name]).toFixed(3))
    }
    return command
  }

  // One run at a time; a drag queues only its latest position.
  function run(command) {
    if (previewMode) return
    if (applier.running) { queuedCommand = command; return }
    applier.command = command
    applier.running = true
  }

  function apply() {
    run(commandFor("", 0))
  }

  // While a slider is held: show the value under the pointer without saving it.
  function preview(name, value) {
    run(commandFor(name, value))
  }

  function commit(name, value) {
    endTransition()
    root[name] = value
    if (!pictureEnabled && modified) pictureEnabled = true
    apply()
    persist()
  }

  function setEnabled(on) {
    pictureEnabled = on === true
    apply()
    persist()
  }

  function resetAll() {
    endTransition()
    for (var i = 0; i < controlNames.length; i++) root[controlNames[i]] = controls[controlNames[i]][2]
    pictureEnabled = true
    apply()
    persist()
  }

  // ---- Sections

  function toggleSection(name) {
    var next = { picture: collapsed.picture === true, color: collapsed.color === true, presets: collapsed.presets === true,
      schedule: collapsed.schedule === true }
    next[name] = !next[name]
    collapsed = next
    if (name === "presets") deletingPreset = -1
    persist()
  }

  // ---- Presets

  function currentValues() {
    var values = {}
    for (var i = 0; i < controlNames.length; i++) values[controlNames[i]] = root[controlNames[i]]
    return values
  }

  function matchesCurrent(values) {
    if (!values) return false
    for (var i = 0; i < controlNames.length; i++)
      if (Math.abs(Number(values[controlNames[i]]) - root[controlNames[i]]) > 0.0005) return false
    return true
  }

  function presetIndex(name) {
    for (var i = 0; i < presets.length; i++) if (presets[i].name === name) return i
    return -1
  }

  // "Movie", then "Movie 2", "Movie 3"… when the name is taken by another row.
  function uniqueName(wanted, exceptIndex) {
    var base = cleanName(wanted)
    if (base === "") base = strings.t("presets.defaultName")
    var name = base
    for (var n = 2; presetIndex(name) !== -1 && presetIndex(name) !== exceptIndex; n++) {
      var suffix = " " + n
      name = base.substring(0, maxPresetName - suffix.length) + suffix
    }
    return name
  }

  function copyPresets() {
    var list = []
    for (var i = 0; i < presets.length; i++) list.push({ name: presets[i].name, values: presets[i].values })
    return list
  }

  // A popup card is never given the keyboard, so names are typed into
  // Omarchy's own input prompt. The card closes while it is up and comes
  // back when it is answered.
  function askName(pending, prompt) {
    if (previewMode || namePrompt.running) return
    deletingPreset = -1
    pendingName = pending
    namePrompt.command = ["omarchy-menu-input", prompt]
    namePrompt.running = true
  }

  function nameAnswered(text) {
    var pending = pendingName
    pendingName = null
    var name = cleanName(text)
    if (pending && name !== "") {
      if (pending.kind === "add") addPreset(name, pending.values)
      else if (pending.kind === "time") setSlotTime(pending.index, name)
      else renamePreset(presetIndex(pending.name), name)
    }
    open()
  }

  // New preset from the given values, or from what the sliders show now.
  function addPreset(name, values) {
    if (presets.length >= maxPresets) return
    var list = copyPresets()
    list.push({ name: uniqueName(name, -1), values: values || currentValues() })
    presets = list
    persist()
  }

  // Overwrite a preset with what the sliders show now.
  function savePreset(index) {
    if (index < 0 || index >= presets.length) return
    var list = copyPresets()
    list[index] = { name: list[index].name, values: currentValues() }
    presets = list
    persist()
  }

  function renamePreset(index, name) {
    if (index < 0 || index >= presets.length) return
    if (cleanName(name) === "") return
    var list = copyPresets()
    var renamed = uniqueName(name, index)
    // The schedule names its presets; keep it pointing at this one.
    var slots = []
    for (var i = 0; i < scheduleSlots.length; i++)
      slots.push({ time: scheduleSlots[i].time, preset: scheduleSlots[i].preset === list[index].name ? renamed : scheduleSlots[i].preset })
    if (defaultPreset === list[index].name) defaultPreset = renamed
    list[index] = { name: renamed, values: list[index].values }
    presets = list
    scheduleSlots = slots
    persist()
  }

  function deletePreset(index) {
    deletingPreset = -1
    if (index < 0 || index >= presets.length) return
    var list = copyPresets()
    var removed = list.splice(index, 1)[0].name
    presets = list
    if (defaultPreset === removed) defaultPreset = ""
    // A scheduled time with nothing to switch to goes with it.
    var slots = []
    for (var i = 0; i < scheduleSlots.length; i++)
      if (scheduleSlots[i].preset !== removed) slots.push(scheduleSlots[i])
    scheduleSlots = slots
    persist()
    scheduleTick()
  }

  function applyPreset(index) {
    if (index < 0 || index >= presets.length) return
    endTransition()
    var values = presets[index].values
    for (var i = 0; i < controlNames.length; i++) {
      var name = controlNames[i]
      root[name] = snap(values[name], controls[name][0], controls[name][1], 0.01)
    }
    pictureEnabled = true
    apply()
    persist()
  }

  Timer {
    // An armed delete button stands down by itself.
    id: deleteDisarm
    interval: 3000
    onTriggered: root.deletingPreset = -1
  }

  // ---- Schedule

  // A bar exists per monitor, so several of these widgets may be alive; only
  // the first one keeps time.
  function keepsSchedule() {
    if (previewMode) return false
    var peers = bar && typeof bar.moduleWidgets === "function" ? bar.moduleWidgets(moduleName) : null
    return !peers || peers.length === 0 || peers[0] === root
  }

  function slotDate(time, dayOffset, now) {
    var parts = time.split(":")
    return new Date(now.getFullYear(), now.getMonth(), now.getDate() + dayOffset, Number(parts[0]), Number(parts[1]), 0, 0)
  }

  // The slot whose start came most recently: { slot, start, stamp }, or null.
  function currentSlot(now) {
    var best = null
    for (var i = 0; i < scheduleSlots.length; i++) {
      var start = slotDate(scheduleSlots[i].time, 0, now)
      if (start > now) start = slotDate(scheduleSlots[i].time, -1, now)
      if (!best || start > best.start) best = { slot: scheduleSlots[i], start: start }
    }
    if (best) {
      var d = best.start
      best.stamp = d.getFullYear() + "-" + (d.getMonth() + 1) + "-" + d.getDate() + " " + best.slot.time + " " + best.slot.preset
    }
    return best
  }

  // The slot that starts next: { slot, start }, or null.
  function nextSlot(now) {
    var best = null
    for (var i = 0; i < scheduleSlots.length; i++) {
      var start = slotDate(scheduleSlots[i].time, 0, now)
      if (start <= now) start = slotDate(scheduleSlots[i].time, 1, now)
      if (!best || start < best.start) best = { slot: scheduleSlots[i], start: start }
    }
    return best
  }

  // Carry out whatever the schedule says is due, then sleep until the next
  // start. Waking at least once a minute covers suspend and clock changes.
  function scheduleTick() {
    scheduleTimer.stop()
    var now = new Date()
    var upcoming = nextSlot(now)
    scheduleSummary = !upcoming ? "" : strings.t("schedule.next").arg(upcoming.slot.preset).arg(upcoming.slot.time)
    if (!scheduleEnabled || scheduleSlots.length === 0) { if (transition) endTransition(); return }
    if (!keepsSchedule() || !settingsArrived()) return

    var due = currentSlot(now)
    var index = due ? presetIndex(due.slot.preset) : -1
    if (index !== -1 && due.stamp !== scheduleStamp && !(transition && transition.stamp === due.stamp)) {
      var remaining = transitionMs - (now.getTime() - due.start.getTime())
      beginTransition(presets[index].values, Math.max(0, remaining), due.stamp)
    }

    scheduleTimer.interval = Math.max(250, Math.min(60000, upcoming.start.getTime() - Date.now() + 50))
    scheduleTimer.start()
  }

  function beginTransition(target, durationMs, stamp) {
    if (durationMs < 400) {
      transition = null
      transitionTimer.stop()
      finishTransition(target, stamp)
      return
    }
    transition = { from: currentValues(), to: target, startMs: Date.now(), durationMs: durationMs, stamp: stamp }
    // About 150 steps, never faster than five a second: each one is a new shader.
    transitionTimer.interval = Math.max(200, Math.min(5000, Math.round(durationMs / 150)))
    transitionTimer.start()
  }

  function stepTransition() {
    if (!transition) { transitionTimer.stop(); return }
    var t = (Date.now() - transition.startMs) / transition.durationMs
    if (t >= 1) {
      var done = transition
      transition = null
      transitionTimer.stop()
      finishTransition(done.to, done.stamp)
      return
    }
    for (var i = 0; i < controlNames.length; i++) {
      var name = controlNames[i]
      var from = Number(transition.from[name])
      root[name] = Number((from + (Number(transition.to[name]) - from) * t).toFixed(3))
    }
    apply()
  }

  function finishTransition(target, stamp) {
    for (var i = 0; i < controlNames.length; i++) {
      var name = controlNames[i]
      root[name] = snap(target[name], controls[name][0], controls[name][1], 0.01)
    }
    scheduleStamp = stamp
    apply()
    persist()
  }

  // A hand on the sliders outranks the schedule until its next start.
  function endTransition() {
    if (!transition) return
    scheduleStamp = transition.stamp
    transition = null
    transitionTimer.stop()
  }

  function saveSchedule() {
    persist()
    scheduleTick()
  }

  function setScheduleEnabled(on) {
    scheduleEnabled = on === true
    // Switching it on mid-slot leaves the picture alone until the next start.
    var due = currentSlot(new Date())
    if (scheduleEnabled && due) scheduleStamp = due.stamp
    saveSchedule()
  }

  function sortedSlots(list) {
    list.sort(function(a, b) { return a.time < b.time ? -1 : a.time > b.time ? 1 : 0 })
    return list
  }

  function copySlots() {
    var list = []
    for (var i = 0; i < scheduleSlots.length; i++) list.push({ time: scheduleSlots[i].time, preset: scheduleSlots[i].preset })
    return list
  }

  // Editing the plan never changes the picture by itself: whatever slot is
  // current afterwards counts as already done.
  function setSlots(list) {
    scheduleSlots = sortedSlots(list)
    var due = currentSlot(new Date())
    if (due && !transition) scheduleStamp = due.stamp
    saveSchedule()
  }

  function addSlot() {
    if (scheduleSlots.length >= maxSlots || presets.length === 0) return
    // First free one of morning, evening, midday.
    var candidates = ["08:00", "20:00", "13:00", "23:00"]
    var time = candidates[0]
    for (var i = 0; i < candidates.length; i++) {
      var taken = false
      for (var j = 0; j < scheduleSlots.length; j++) if (scheduleSlots[j].time === candidates[i]) taken = true
      if (!taken) { time = candidates[i]; break }
    }
    var list = copySlots()
    list.push({ time: time, preset: presets[activePreset !== -1 ? activePreset : 0].name })
    setSlots(list)
  }

  function removeSlot(index) {
    var list = copySlots()
    list.splice(index, 1)
    setSlots(list)
  }

  function setSlotTime(index, time) {
    var parsed = parseTime(time)
    if (parsed === "" || index < 0 || index >= scheduleSlots.length) return
    var list = copySlots()
    list[index].time = parsed
    setSlots(list)
  }

  function shiftSlotTime(index, minutes) {
    if (index < 0 || index >= scheduleSlots.length) return
    var parts = scheduleSlots[index].time.split(":")
    var total = ((Number(parts[0]) * 60 + Number(parts[1]) + minutes) % 1440 + 1440) % 1440
    setSlotTime(index, Math.floor(total / 60) + ":" + (total % 60 < 10 ? "0" : "") + total % 60)
  }

  // Step a slot to the next (or previous) preset in the list.
  function cycleSlotPreset(index, step) {
    if (index < 0 || index >= scheduleSlots.length || presets.length === 0) return
    var at = presetIndex(scheduleSlots[index].preset)
    var list = copySlots()
    list[index].preset = presets[((at + step) % presets.length + presets.length) % presets.length].name
    setSlots(list)
  }

  function setTransition(amount, unit) {
    transitionAmount = Math.round(Math.max(0, Math.min(120, amount)))
    transitionUnit = unit === "minutes" ? "minutes" : "seconds"
    persist()
  }

  Timer {
    id: scheduleTimer
    onTriggered: root.scheduleTick()
  }

  Timer {
    id: transitionTimer
    repeat: true
    onTriggered: root.stepTransition()
  }

  Process {
    id: namePrompt
    stdout: StdioCollector {
      onStreamFinished: root.nameAnswered(text)
    }
  }

  Process {
    id: applier
    stderr: SplitParser {
      onRead: function(line) { if (String(line).trim() !== "") console.warn("picture:", String(line)) }
    }
    onExited: {
      if (root.queuedCommand) {
        var next = root.queuedCommand
        root.queuedCommand = null
        root.run(next)
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && String(event.name) === "configreloaded" && root.settingsArrived()) root.apply()
    }
  }

  Connections {
    target: root.bar
    ignoreUnknownSignals: true
    function onActivePopoutChanged() {
      if (root.opened && root.bar && root.bar.activePopout !== root) root.opened = false
    }
  }

  IpcHandler {
    target: "picture"

    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.setEnabled(!root.pictureEnabled) }
    function reset(): void { root.resetAll() }
    // omarchy-shell picture preset Movie
    function preset(name: string): string {
      var index = root.presetIndex(root.cleanName(name))
      if (index === -1) return "no preset named " + root.cleanName(name)
      root.applyPreset(index)
      return root.presets[index].name
    }
    // Save the current sliders under a name: a new preset, or over an old one.
    function savePreset(name: string): string {
      var clean = root.cleanName(name)
      if (clean === "") return "usage: savePreset <name>"
      var index = root.presetIndex(clean)
      if (index === -1) {
        if (root.presets.length >= root.maxPresets) return "no room for another preset"
        root.addPreset(clean)
      } else {
        root.savePreset(index)
      }
      return clean
    }
    function deletePreset(name: string): string {
      var index = root.presetIndex(root.cleanName(name))
      if (index === -1) return "no preset named " + root.cleanName(name)
      root.deletePreset(index)
      return "deleted"
    }
    function presets(): string {
      var names = []
      for (var i = 0; i < root.presets.length; i++) names.push(root.presets[i].name)
      return names.join("\n")
    }
    // omarchy-shell picture defaultPreset Daytime   ("none" keeps the last used picture)
    function defaultPreset(name: string): string {
      var clean = root.cleanName(name)
      if (clean === "" || clean === "none") {
        root.defaultPreset = ""
      } else {
        if (root.presetIndex(clean) === -1) return "no preset named " + clean
        root.defaultPreset = clean
      }
      root.persist()
      return root.defaultPreset === "" ? "none" : root.defaultPreset
    }
    // omarchy-shell picture schedule on|off
    function schedule(enabled: string): string {
      root.setScheduleEnabled(enabled === "on" || enabled === "true")
      return root.scheduleEnabled ? "on" : "off"
    }
    // omarchy-shell picture adjust contrast 1.15
    function adjust(name: string, value: string): string {
      var range = root.controls[name]
      if (!range || !isFinite(Number(value))) return "usage: adjust " + root.controlNames.join("|") + " <number>"
      root.commit(name, root.snap(value, range[0], range[1], 0.01))
      return name + " " + root[name]
    }
  }

  // ---- Bar icon

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F0197}"
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.setEnabled(!root.pictureEnabled)
      else root.toggle()
    }
  }

  // ---- Popup

  // A section title that folds its section away when clicked.
  component SectionToggle: Item {
    id: header

    property string section: ""
    property string title: ""
    property string detail: ""
    readonly property bool folded: root.collapsed[section] === true

    width: parent ? parent.width : Style.space(280)
    implicitHeight: Math.max(headerTitle.implicitHeight, chevron.implicitHeight) + Style.space(4)

    Text {
      id: chevron
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: header.folded ? (Commons.I18n.rightToLeft ? "\u{F0141}" : "\u{F0142}") : "\u{F0140}"
      color: headerMouse.containsMouse ? root.foreground : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.icon
    }

    PanelSectionHeader {
      id: headerTitle
      anchors.left: chevron.right
      anchors.leftMargin: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      text: header.title
      foreground: root.foreground
      fontFamily: root.fontFamily
      color: headerMouse.containsMouse ? root.foreground : root.dim
    }

    Text {
      textFormat: Text.PlainText
      anchors.right: parent.right
      anchors.left: headerTitle.right
      anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      horizontalAlignment: Text.AlignRight
      elide: Text.ElideRight
      visible: header.folded
      text: header.detail
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }

    MouseArea {
      id: headerMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.toggleSection(header.section)
    }
  }

  // One saved preset: click the name to apply it; save, rename and delete
  // sit at the end of the row.
  component PresetRow: Item {
    id: presetRow

    required property int index
    required property var modelData
    readonly property bool current: root.activePreset === index
    readonly property bool deleteArmed: root.deletingPreset === index

    width: parent ? parent.width : Style.space(280)
    implicitHeight: Math.max(actions.implicitHeight, presetName.implicitHeight) + Style.space(4)

    MouseArea {
      id: presetMouse
      anchors.fill: parent
      anchors.rightMargin: actions.width
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.applyPreset(presetRow.index)
    }

    Text {
      id: currentMark
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(18)
      text: "\u{F012C}"
      opacity: presetRow.current ? 1 : 0
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.icon
    }

    Text {
      id: presetName
      textFormat: Text.PlainText
      anchors.left: currentMark.right
      anchors.leftMargin: Style.space(4)
      anchors.right: actions.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: presetRow.modelData.name
      elide: Text.ElideRight
      color: presetRow.current || presetMouse.containsMouse ? root.foreground : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: presetRow.current
    }

    Row {
      id: actions
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(4)

      PanelActionButton {
        iconText: "\u{F0193}"
        tooltipText: strings.t("presets.save")
        foreground: root.foreground
        fontFamily: root.fontFamily
        enabled: !presetRow.current
        opacity: enabled ? 1 : 0.35
        onClicked: root.savePreset(presetRow.index)
      }

      PanelActionButton {
        iconText: "\u{F03EB}"
        tooltipText: strings.t("presets.rename")
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: root.askName({ kind: "rename", name: presetRow.modelData.name },
          strings.t("presets.renamePrompt").arg(presetRow.modelData.name))
      }

      PanelActionButton {
        iconText: presetRow.deleteArmed ? "\u{F012C}" : "\u{F0A7A}"
        tooltipText: presetRow.deleteArmed ? strings.t("presets.deleteConfirm") : strings.t("presets.delete")
        foreground: presetRow.deleteArmed ? (root.bar ? root.bar.urgent : Commons.Color.urgent) : root.foreground
        fontFamily: root.fontFamily
        bordered: presetRow.deleteArmed
        onClicked: {
          if (presetRow.deleteArmed) {
            root.deletePreset(presetRow.index)
          } else {
            root.deletingPreset = presetRow.index
            deleteDisarm.restart()
          }
        }
      }
    }
  }

  // One scheduled change: its start time, the preset it moves to, and remove.
  component SlotRow: Item {
    id: slotRow

    required property int index
    required property var modelData

    width: parent ? parent.width : Style.space(280)
    implicitHeight: Math.max(slotTime.implicitHeight, slotRemove.implicitHeight) + Style.space(4)

    Button {
      id: slotTime
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: slotRow.modelData.time
      bordered: true
      foreground: root.foreground
      fontFamily: root.fontFamily
      tooltipText: strings.t("schedule.timeTooltip")
      onClicked: root.askName({ kind: "time", index: slotRow.index },
        strings.t("schedule.timePrompt").arg(slotRow.modelData.preset))

      // Above the button so the wheel nudges the time without a click.
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: function(wheel) { root.shiftSlotTime(slotRow.index, wheel.angleDelta.y > 0 ? 5 : -5) }
      }
    }

    Button {
      anchors.left: slotTime.right
      anchors.leftMargin: Style.space(8)
      anchors.right: slotRemove.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: slotRow.modelData.preset
      leftAlign: true
      foreground: root.foreground
      fontFamily: root.fontFamily
      tooltipText: strings.t("schedule.presetTooltip")
      onClicked: root.cycleSlotPreset(slotRow.index, 1)
      onRightClicked: root.cycleSlotPreset(slotRow.index, -1)
    }

    PanelActionButton {
      id: slotRemove
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      iconText: "\u{F0156}"
      tooltipText: strings.t("schedule.remove")
      foreground: root.foreground
      fontFamily: root.fontFamily
      onClicked: root.removeSlot(slotRow.index)
    }
  }

  component SliderRow: Column {
    id: row

    property string name: ""
    property string label: ""
    property real minimum: 0
    property real maximum: 1
    property real neutral: 1
    property real value: 0
    // "percent" (1.0 reads 100%), "signed" (0.25 reads +25) or "plain" (1.00).
    property string format: "percent"
    readonly property alias dragging: slider.dragging

    // The slider reports presses and releases, not double-clicks: two
    // releases in quick succession at about the same spot count as one.
    property real lastReleaseAt: 0
    property real lastReleaseValue: 0

    function released(v) {
      var now = Date.now()
      var doubleClick = now - lastReleaseAt <= Qt.styleHints.mouseDoubleClickInterval
        && Math.abs(v - lastReleaseValue) <= (maximum - minimum) * 0.04
      lastReleaseAt = doubleClick ? 0 : now
      lastReleaseValue = v
      root.commit(name, doubleClick ? neutral : v)
    }

    width: parent ? parent.width : Style.space(280)
    spacing: Style.space(4)

    function display(v) {
      if (format === "plain") return Commons.I18n.formatNumber(v, 2)
      var whole = Math.round(v * 100)
      if (format === "signed") return (whole > 0 ? "+" : "") + Commons.I18n.formatNumber(whole)
      return strings.t("percent").arg(Commons.I18n.formatNumber(whole))
    }

    Item {
      width: parent.width
      height: rowLabel.implicitHeight

      Text {
        id: rowLabel
        textFormat: Text.PlainText
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: row.label
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: true
      }

      Text {
        textFormat: Text.PlainText
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: row.display(slider.liveValue)
        color: slider.dragging ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
    }

    PanelSlider {
      id: slider
      width: parent.width
      bar: root.bar
      minimum: row.minimum
      maximum: row.maximum
      step: 0.01
      value: row.value
      onMoved: function(v) { root.preview(row.name, root.snap(v, minimum, maximum, step)) }
      onReleased: function(v) { row.released(root.snap(v, minimum, maximum, step)) }
      onRightClicked: root.commit(row.name, row.neutral)
    }
  }

  PopupCard {
    id: card
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    contentWidth: card.fittedContentWidth(Style.space(320))
    contentHeight: card.fittedContentHeight(contentColumn.implicitHeight)

    Flickable {
      id: contentFlick
      anchors.fill: parent
      contentWidth: width
      contentHeight: contentColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      interactive: contentHeight > height && !root.anyDragging
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

    Column {
      id: contentColumn
      width: contentFlick.width
      spacing: Style.space(12)

      PanelHero {
        width: parent.width
        title: strings.t("title")
        meta: !root.modified ? strings.t("meta.unchanged")
          : !root.pictureEnabled ? strings.t("meta.off")
          : root.activePreset !== -1 ? root.presets[root.activePreset].name : strings.t("meta.on")
        foreground: root.foreground
        fontFamily: root.fontFamily

        iconComponent: Component {
          Text {
            textFormat: Text.PlainText
            text: "\u{F0197}"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.display
          }
        }

        trailingControl: Component {
          Row {
            spacing: Style.space(10)

            PanelActionButton {
              anchors.verticalCenter: parent.verticalCenter
              iconText: "\u{F099B}"
              tooltipText: strings.t("reset.tooltip")
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: root.modified
              onClicked: root.resetAll()
            }

            ToggleSwitch {
              anchors.verticalCenter: parent.verticalCenter
              trackHeight: Math.round(Style.font.body * 1.2)
              cursorPad: Style.space(3)
              checked: root.pictureEnabled
              foreground: root.foreground
              onToggled: root.setEnabled(!root.pictureEnabled)
            }
          }
        }
      }

      PanelSeparator { foreground: root.foreground }

      SectionToggle {
        section: "picture"
        title: strings.t("picture")
      }

      Column {
        width: parent.width
        spacing: Style.space(8)
        visible: root.collapsed.picture !== true

        SliderRow {
          id: brightnessRow
          name: "brightness"
          label: strings.t("brightness")
          minimum: 0.5
          maximum: 1.5
          value: root.brightness
        }

        SliderRow {
          id: contrastRow
          name: "contrast"
          label: strings.t("contrast")
          minimum: 0.5
          maximum: 1.5
          value: root.contrast
        }

        SliderRow {
          id: saturationRow
          name: "saturation"
          label: strings.t("saturation")
          minimum: 0
          maximum: 2
          value: root.saturation
        }

        SliderRow {
          id: gammaRow
          name: "gamma"
          label: strings.t("gamma")
          minimum: 0.5
          maximum: 1.5
          format: "plain"
          value: root.gamma
        }

        SliderRow {
          id: warmthRow
          name: "warmth"
          label: strings.t("warmth")
          minimum: -1
          maximum: 1
          neutral: 0
          format: "signed"
          value: root.warmth
        }
      }

      PanelSeparator { foreground: root.foreground }

      SectionToggle {
        section: "color"
        title: strings.t("color")
      }

      Column {
        width: parent.width
        spacing: Style.space(8)
        visible: root.collapsed.color !== true

        SliderRow {
          id: tintRow
          name: "tint"
          label: strings.t("tint")
          minimum: -1
          maximum: 1
          neutral: 0
          format: "signed"
          value: root.tint
        }

        SliderRow {
          id: redRow
          name: "red"
          label: strings.t("red")
          minimum: 0.5
          maximum: 1.5
          value: root.red
        }

        SliderRow {
          id: greenRow
          name: "green"
          label: strings.t("green")
          minimum: 0.5
          maximum: 1.5
          value: root.green
        }

        SliderRow {
          id: blueRow
          name: "blue"
          label: strings.t("blue")
          minimum: 0.5
          maximum: 1.5
          value: root.blue
        }
      }

      PanelSeparator { foreground: root.foreground }

      SectionToggle {
        section: "presets"
        title: strings.t("presets")
        detail: root.activePreset !== -1 ? root.presets[root.activePreset].name
          : strings.tn("presets.count", root.presets.length).arg(Commons.I18n.formatNumber(root.presets.length))
      }

      Column {
        width: parent.width
        spacing: Style.space(4)
        visible: root.collapsed.presets !== true

        Text {
          textFormat: Text.PlainText
          visible: root.presets.length === 0
          width: parent.width
          wrapMode: Text.WordWrap
          text: strings.t("presets.empty")
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Repeater {
          model: root.presets
          PresetRow {}
        }

        Item { width: 1; height: Style.space(2) }

        Button {
          visible: root.presets.length < root.maxPresets
          text: strings.t("presets.add")
          iconText: "\u{F0415}"
          bordered: true
          foreground: root.foreground
          fontFamily: root.fontFamily
          tooltipText: strings.t("presets.addTooltip")
          onClicked: root.askName({ kind: "add", values: root.currentValues() }, strings.t("presets.addPrompt"))
        }

        Item {
          visible: root.presets.length > 0
          width: parent.width
          implicitHeight: Math.max(startupLabel.implicitHeight, startupChoice.implicitHeight) + Style.space(6)

          Text {
            id: startupLabel
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("presets.startup")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          Button {
            id: startupChoice
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width - startupLabel.width - Style.space(12))
            text: root.defaultPreset !== "" ? root.defaultPreset : strings.t("presets.startupLast")
            bordered: true
            foreground: root.foreground
            fontFamily: root.fontFamily
            tooltipText: strings.t("presets.startupTooltip")
            onClicked: root.cycleDefaultPreset(1)
            onRightClicked: root.cycleDefaultPreset(-1)
          }
        }
      }

      PanelSeparator { foreground: root.foreground }

      SectionToggle {
        section: "schedule"
        title: strings.t("schedule")
        detail: !root.scheduleEnabled ? strings.t("schedule.off")
          : root.scheduleSummary !== "" ? root.scheduleSummary : strings.t("schedule.empty")
      }

      Column {
        width: parent.width
        spacing: Style.space(8)
        visible: root.collapsed.schedule !== true

        Item {
          width: parent.width
          implicitHeight: Math.max(scheduleLabel.implicitHeight, scheduleSwitch.implicitHeight)

          Column {
            id: scheduleLabel
            anchors.left: parent.left
            anchors.right: scheduleSwitch.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(1)

            Text {
              textFormat: Text.PlainText
              width: parent.width
              text: strings.t("schedule.follow")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              elide: Text.ElideRight
            }

            Text {
              textFormat: Text.PlainText
              width: parent.width
              visible: text !== ""
              text: !root.scheduleEnabled ? ""
                : root.transition ? strings.t("schedule.changing")
                : root.scheduleSummary
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }
          }

          ToggleSwitch {
            id: scheduleSwitch
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            trackHeight: Math.round(Style.font.body * 1.2)
            cursorPad: Style.space(3)
            checked: root.scheduleEnabled
            foreground: root.foreground
            onToggled: root.setScheduleEnabled(!root.scheduleEnabled)
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: root.presets.length === 0
          width: parent.width
          wrapMode: Text.WordWrap
          text: strings.t("schedule.needsPresets")
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Repeater {
          model: root.scheduleSlots
          SlotRow {}
        }

        Button {
          visible: root.scheduleSlots.length < root.maxSlots && root.presets.length > 0
          text: strings.t("schedule.add")
          iconText: "\u{F0415}"
          bordered: true
          foreground: root.foreground
          fontFamily: root.fontFamily
          tooltipText: strings.t("schedule.addTooltip")
          onClicked: root.addSlot()
        }

        Column {
          width: parent.width
          spacing: Style.space(4)

          Item {
            width: parent.width
            height: Math.max(transitionLabel.implicitHeight, unitRow.implicitHeight)

            Text {
              id: transitionLabel
              textFormat: Text.PlainText
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("schedule.transition")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }

            Row {
              id: unitRow
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                rightPadding: Style.space(4)
                text: Commons.I18n.formatNumber(Math.round(transitionSlider.liveValue))
                color: transitionSlider.dragging ? root.foreground : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Button {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("schedule.seconds")
                selected: root.transitionUnit === "seconds"
                fontSize: Style.font.caption
                verticalPadding: Style.space(2)
                horizontalPadding: Style.space(6)
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.setTransition(root.transitionAmount, "seconds")
              }

              Button {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("schedule.minutes")
                selected: root.transitionUnit === "minutes"
                fontSize: Style.font.caption
                verticalPadding: Style.space(2)
                horizontalPadding: Style.space(6)
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.setTransition(root.transitionAmount, "minutes")
              }
            }
          }

          PanelSlider {
            id: transitionSlider
            width: parent.width
            bar: root.bar
            minimum: 0
            maximum: 120
            step: 1
            integer: true
            value: root.transitionAmount
            onReleased: function(v) { root.setTransition(v, root.transitionUnit) }
          }
        }
      }

      PanelSeparator { foreground: root.foreground }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        wrapMode: Text.WordWrap
        text: strings.t("hint")
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }
    }
    }
  }
}
