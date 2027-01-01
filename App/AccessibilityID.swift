import Foundation

/// Stable accessibility identifiers shared by the UI and the XCUITests.
/// Per-timer identifiers append the timer name: `"\(AccessibilityID.timerCell).\(name)"`.
enum AccessibilityID {
    // Root navigation
    static let tabTimers = "tab.timers"
    static let tabPresets = "tab.presets"
    static let tabHistory = "tab.history"
    static let tabSettings = "tab.settings"

    // Ringing banner
    static let ringStop = "ring.stop"
    static let ringAdd = "ring.add"
    static let ringSnooze = "ring.snooze"

    // Board
    static let addTimerButton = "board.add"
    static let layoutToggle = "board.layout"
    static let boardPicker = "board.picker"
    static let searchField = "board.search"
    static let timerCell = "board.timer"            // + ".<name>"
    static let timerCellTime = "board.timer.time"   // + ".<name>": headline label text
    static let timerCellStart = "board.timer.start" // + ".<name>": start / pause toggle
    static let watchRun = "board.watchRun"          // + ".<name>": a timer running on Apple Watch

    // Text input
    static let textTimerButton = "board.textTimer"
    static let textTimerField = "textTimer.field"
    static let textTimerPreview = "textTimer.preview"

    // Editor
    static let editorName = "editor.name"
    static let editorKind = "editor.kind"           // segmented picker: Countdown / Stopwatch / Alarm / Program
    static let editorMinutes = "editor.minutes"     // minutes text field (countdown)
    static let editorSeconds = "editor.seconds"     // seconds text field (countdown)
    static let editorCountIn = "editor.countIn"     // count-in seconds stepper
    static let editorOvercount = "editor.overcount" // toggle
    static let editorAddSegment = "editor.addSegment"
    static let editorQuickAddDefault = "editor.quickAdd.default" // toggle: use the app's default amounts
    static let quickAddChoice = "quickAdd.choice"   // + ".<seconds>": amount row in a quick-add picker
    static let startQuickAddChoice = "startQuickAdd.choice"   // + ".<seconds>": amount row in a start-time picker
    static let editorStartQuickAddDefault = "editor.startQuickAdd.useDefault" // toggle "Use default" in the editor
    static let cardStartTime = "board.timer.startTime"       // + ".<timer name>": tile's start-time "+" button
    static let editorSave = "editor.save"
    static let editorCancel = "editor.cancel"

    // Running detail
    static let detailTime = "detail.time"           // headline label (count-in digit, mm:ss, +mm:ss)
    static let detailPhase = "detail.phase"         // "Get ready" / segment name / "Overtime" / "Paused"
    static let detailStart = "detail.start"
    static let detailPause = "detail.pause"
    static let detailResume = "detail.resume"
    static let detailStop = "detail.stop"
    static let detailAddTime = "detail.addTime"     // + ".<seconds>": quick-add ("+10s") buttons
    static let detailQuickAddEdit = "detail.addTime.edit"
    static let detailStartTime = "detail.startTime"           // + ".<seconds>": start-time "+1m" buttons (idle countdown)
    static let detailStartTimeMinus = "detail.startTimeMinus" // + ".<seconds>": start-time "−1m" buttons
    static let detailLap = "detail.lap"
    static let detailStats = "detail.stats"

    // Stopwatch laps
    static let lapCurrent = "lap.current"           // running lap number and time
    static let lapReference = "lap.reference"       // "Compare to" picker
    static let lapRow = "lap.row"                   // + ".<lap number>"
    static let lapUndo = "lap.undo"

    // Presets
    static let presetRow = "presets.row"            // + ".<name>"
    static let presetImport = "presets.import"
    static let presetExport = "presets.export"

    // History
    static let historyList = "history.list"
    static let historyExportCSV = "history.export.csv"
    static let historyExportJSON = "history.export.json"
    static let historyEventRow = "history.event"    // + ".<kind>"

    // Settings
    // Rows of the first page
    static let settingsCountIn = "settings.countIn"
    static let settingsSounds = "settings.sounds"
    static let settingsRinging = "settings.ringing"
    static let settingsAlarms = "settings.alarms"
    static let settingsDisplay = "settings.display"
    static let settingsQuickAdd = "settings.quickAdd"
    static let settingsStartQuickAdd = "settings.startQuickAdd"
    static let settingsSiri = "settings.siri"
    static let settingsData = "settings.data"
    static let settingsAbout = "settings.about"
    // Controls on the pages
    static let settingsSiriPage = "settings.siri.page"
    static let settingsCountInSeconds = "settings.countIn.seconds"
    static let settingsCountInTick = "settings.countIn.tick"
    static let settingsTickTurnOn = "settings.countIn.tick.turnOn"
    static let settingsCountInHaptic = "settings.countIn.haptic"
    static let settingsCountInSpoken = "settings.countIn.spoken"
    static let settingsDefaultSound = "settings.defaultSound"
    static let settingsSpeak = "settings.speak"
    static let settingsSpeakTurnOn = "settings.speak.turnOn"
    static let settingsCountdownVoice = "settings.countdownVoice"
    static let settingsHaptics = "settings.haptics"
    static let settingsHapticsTurnOn = "settings.haptics.turnOn"
    static let settingsRingAtZero = "settings.ring.atZero"       // also in the timer editor
    static let settingsRingOvertime = "settings.ring.overtime"   // also in the timer editor
    static let settingsRingSummary = "settings.ring.summary"
    static let settingsUseAlarmKit = "settings.useAlarmKit"
    static let settingsAccessState = "settings.access.state"
    static let settingsAccessStep = "settings.access.step"       // the one button that improves the access
    static let settingsTimerFont = "settings.timerFont"
    static let settingsBoardLayout = "settings.boardLayout"
    static let settingsKeepScreenOn = "settings.keepScreenOn"
    static let settingsStartQuickAddFollows = "settings.startQuickAdd.follows"  // toggle "Same as Quick Add Buttons"
}
