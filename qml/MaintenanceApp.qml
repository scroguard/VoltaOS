import QtQuick
import QtQuick.Window
import VoltaApp 1.0

// MAINTENANCE TRACKER — touchscreen-first vehicle service tracker for Volta OS.
// Tracks oil changes, transmission fluid/filter, tire rotations, brakes, and coolant
// with editable intervals, prior service mileage/date entry, history, and due-soon reminders.
Rectangle {
    id: root
    property bool lightTheme: false
    color: lightTheme ? "#FFFFFF" : "#171717"
    clip: true

    readonly property real u: (Window.window && Window.window.uPx) ? Window.window.uPx : 1.12
    readonly property color bgCard:    lightTheme ? "#F3F4F6" : "#222326"
    readonly property color bgCard2:   lightTheme ? "#E7E8EC" : "#2D2E32"
    readonly property color bgModal:   lightTheme ? "#FFFFFF" : "#1F2023"
    readonly property color brd:       lightTheme ? "#D8DADF" : "#34353A"
    readonly property color txt:       lightTheme ? "#171717" : "#FFFFFF"
    readonly property color txtSub:    lightTheme ? "#666970" : "#A2A3A5"
    readonly property color txtHint:   lightTheme ? "#8C8F96" : "#75777D"
    readonly property color accent:    "#2E78FF"
    readonly property color okCol:     "#25CB55"
    readonly property color warnCol:   "#F5A623"
    readonly property color errCol:    "#ED4E3B"

    // Absorb background gestures so the map underneath never scrolls
    Item {
        anchors.fill: parent
        z: -1
        DragHandler { target: null }
        WheelHandler { target: null; onWheel: (event) => { event.accepted = true } }
        MouseArea { anchors.fill: parent; preventStealing: true }
    }

    function fmtNum(v) {
        var n = Math.round(Number(v) || 0)
        var neg = n < 0
        var s = String(Math.abs(n))
        var out = ""
        for (var i = 0; i < s.length; i++) {
            if (i > 0 && (s.length - i) % 3 === 0) out += ","
            out += s.charAt(i)
        }
        return (neg ? "-" : "") + out
    }

    function statusColor(status) {
        if (status === "overdue")  return root.errCol
        if (status === "due_soon") return root.warnCol
        if (status === "ok")       return root.okCol
        return root.accent
    }

    function statusBadgeLabel(status) {
        if (status === "overdue")  return qsTr("OVERDUE")
        if (status === "due_soon") return qsTr("DUE SOON")
        if (status === "ok")       return qsTr("OK")
        return qsTr("SETUP")
    }

    function daysInMonth(year, month) {
        return new Date(year, month, 0).getDate()
    }

    function parseDateParts(iso) {
        var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso || "")
        if (m) return { y: parseInt(m[1], 10), m: parseInt(m[2], 10), d: parseInt(m[3], 10) }
        var now = new Date()
        return { y: now.getFullYear(), m: now.getMonth() + 1, d: now.getDate() }
    }

    function formatIsoDate(y, m, d) {
        var maxD = daysInMonth(y, m)
        var cd = Math.max(1, Math.min(maxD, d))
        return String(y).padStart(4, "0") + "-" + String(m).padStart(2, "0") + "-" + String(cd).padStart(2, "0")
    }

    function findItemById(id) {
        var arr = Maintenance.items || []
        for (var i = 0; i < arr.length; i++) {
            if (arr[i].id === id) return arr[i]
        }
        return null
    }

    // Active modal state ("", "odo", "reminder", "edit", "log", "history")
    property string activeModal: ""
    property bool   numPadOpen: false
    property string numPadTitle: ""
    property string numPadUnit: "mi"
    property string numPadValue: ""
    property int    numPadMaxVal: 2000000
    property var    numPadCallback: null

    function openNumPad(title, initialVal, unit, maxVal, cb) {
        numPadTitle = title
        numPadUnit = unit || "mi"
        var n = Math.round(Number(initialVal) || 0)
        numPadValue = n > 0 ? String(n) : ""
        numPadMaxVal = maxVal || 2000000
        numPadCallback = cb
        numPadOpen = true
    }

    function closeAllModals() {
        numPadOpen = false
        activeModal = ""
        resetConfirmArmed = false
    }

    // ── Odometer Modal State ──
    property string odoDigits: ""
    function openOdoModal() {
        var cur = Math.round(Maintenance.odometerMiles || 0)
        odoDigits = cur > 0 ? String(cur) : ""
        activeModal = "odo"
    }

    // ── Reminder Modal State ──
    property int reminderDraft: 250
    property bool resetConfirmArmed: false
    function openReminderModal() {
        reminderDraft = Maintenance.reminderThresholdMiles || 250
        resetConfirmArmed = false
        activeModal = "reminder"
    }

    // ── Edit Item Modal State ──
    property string editId: ""
    property string editName: ""
    property string editHint: ""
    property int    editIntervalMiles: 5000
    property int    editIntervalMonths: 6
    property bool   editHasLast: false
    property int    editLastMiles: 0
    property bool   editHasDate: false
    property int    editDateY: 2026
    property int    editDateM: 1
    property int    editDateD: 1
    property string editNotes: ""

    function openEditModal(item) {
        editId = item.id
        editName = item.name
        editHint = item.defaultHint || ""
        editIntervalMiles = item.intervalMiles || 5000
        editIntervalMonths = item.intervalMonths || 0
        editHasLast = !!item.hasLastService
        editLastMiles = item.hasLastService ? Math.round(item.lastServiceMiles || 0) : Math.round(Maintenance.odometerMiles || 0)
        if (item.lastServiceDate && item.lastServiceDate.length === 10) {
            var p = parseDateParts(item.lastServiceDate)
            editHasDate = true
            editDateY = p.y; editDateM = p.m; editDateD = p.d
        } else {
            var t = parseDateParts(Maintenance.todayIso())
            editHasDate = false
            editDateY = t.y; editDateM = t.m; editDateD = t.d
        }
        editNotes = item.notes || ""
        editNotesInput.text = editNotes
        activeModal = "edit"
    }

    // ── Log Service Done Modal State ──
    property string logId: ""
    property string logName: ""
    property int    logMiles: 0
    property int    logDateY: 2026
    property int    logDateM: 1
    property int    logDateD: 1
    property string logNotes: ""

    function openLogModal(item) {
        logId = item.id
        logName = item.name
        logMiles = Math.round(Maintenance.odometerMiles || item.lastServiceMiles || 0)
        var t = parseDateParts(Maintenance.todayIso())
        logDateY = t.y; logDateM = t.m; logDateD = t.d
        logNotes = item.notes || ""
        logNotesInput.text = logNotes
        activeModal = "log"
    }

    // ── History Modal State ──
    property string historyId: ""
    property string historyName: ""
    function openHistoryModal(item) {
        historyId = item.id
        historyName = item.name
        activeModal = "history"
    }

    // ── Reusable Touch Button Component ──
    component TouchBtn: Rectangle {
        id: tb
        property string label: ""
        property color fillCol: root.bgCard2
        property color textCol: root.txt
        property color borderCol: "transparent"
        property int fontSize: 14
        property bool bold: true
        signal clicked()

        height: 44
        radius: 10
        color: tbMa.pressed ? Qt.darker(fillCol, 1.18) : fillCol
        border.color: borderCol
        border.width: borderCol.a > 0 ? 1 : 0

        Text {
            anchors.centerIn: parent
            text: tb.label
            color: tb.textCol
            font.pixelSize: tb.fontSize
            font.weight: tb.bold ? Font.DemiBold : Font.Medium
            elide: Text.ElideRight
            width: Math.min(implicitWidth, parent.width - 16)
            horizontalAlignment: Text.AlignHCenter
        }
        MouseArea {
            id: tbMa
            anchors.fill: parent
            onClicked: tb.clicked()
        }
    }

    // ── Reusable Vector Category Icon ──
    component ServiceIcon: Item {
        id: si
        property string category: "oil"
        property color tint: root.accent
        width: 44; height: 44

        Rectangle {
            anchors.fill: parent
            radius: 12
            color: Qt.rgba(si.tint.r, si.tint.g, si.tint.b, root.lightTheme ? 0.14 : 0.20)
        }
        Canvas {
            anchors.fill: parent
            property string cat: si.category
            property color col: si.tint
            onCatChanged: requestPaint()
            onColChanged: requestPaint()
            onPaint: {
                var c = getContext("2d")
                c.clearRect(0, 0, width, height)
                c.strokeStyle = col
                c.fillStyle = col
                c.lineWidth = 2.4
                c.lineCap = "round"
                c.lineJoin = "round"
                var cx = width / 2, cy = height / 2

                if (cat === "oil") {
                    // Oil drop
                    c.beginPath()
                    c.moveTo(cx, 10)
                    c.bezierCurveTo(cx + 10, 21, cx + 10, 32, cx, 34)
                    c.bezierCurveTo(cx - 10, 32, cx - 10, 21, cx, 10)
                    c.closePath()
                    c.stroke()
                    c.beginPath()
                    c.arc(cx - 2.5, 25, 2.2, 0.3, Math.PI * 0.9)
                    c.stroke()
                } else if (cat === "transmission") {
                    // Gear / cog
                    c.beginPath()
                    c.arc(cx, cy, 7.5, 0, Math.PI * 2)
                    c.stroke()
                    c.beginPath()
                    c.arc(cx, cy, 3, 0, Math.PI * 2)
                    c.fill()
                    for (var i = 0; i < 8; i++) {
                        var a = i * Math.PI / 4
                        c.beginPath()
                        c.moveTo(cx + Math.cos(a) * 8.5, cy + Math.sin(a) * 8.5)
                        c.lineTo(cx + Math.cos(a) * 12.2, cy + Math.sin(a) * 12.2)
                        c.stroke()
                    }
                } else if (cat === "tires") {
                    // Wheel with spokes
                    c.beginPath()
                    c.arc(cx, cy, 12, 0, Math.PI * 2)
                    c.stroke()
                    c.beginPath()
                    c.arc(cx, cy, 4.5, 0, Math.PI * 2)
                    c.stroke()
                    for (var s = 0; s < 5; s++) {
                        var sa = s * (Math.PI * 2 / 5) - Math.PI / 2
                        c.beginPath()
                        c.moveTo(cx + Math.cos(sa) * 4.5, cy + Math.sin(sa) * 4.5)
                        c.lineTo(cx + Math.cos(sa) * 11.5, cy + Math.sin(sa) * 11.5)
                        c.stroke()
                    }
                } else if (cat === "brakes") {
                    // Brake disc + caliper arc
                    c.beginPath()
                    c.arc(cx, cy, 10.5, 0, Math.PI * 2)
                    c.stroke()
                    c.beginPath()
                    c.arc(cx, cy, 3.8, 0, Math.PI * 2)
                    c.stroke()
                    c.lineWidth = 3.6
                    c.beginPath()
                    c.arc(cx, cy, 13.2, -0.75, 0.75)
                    c.stroke()
                } else {
                    // Coolant thermometer
                    c.beginPath()
                    c.moveTo(cx, 11)
                    c.lineTo(cx, 27)
                    c.stroke()
                    c.beginPath()
                    c.arc(cx, 29.5, 4.2, 0, Math.PI * 2)
                    c.fill()
                    // Waves at bottom
                    c.lineWidth = 2
                    c.beginPath()
                    c.moveTo(11, 35); c.quadraticCurveTo(16, 32, 22, 35); c.quadraticCurveTo(28, 38, 33, 35)
                    c.stroke()
                    // Tick marks
                    c.beginPath()
                    c.moveTo(cx + 4, 14); c.lineTo(cx + 8, 14)
                    c.moveTo(cx + 4, 19); c.lineTo(cx + 8, 19)
                    c.stroke()
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // HEADER BAR
    // ══════════════════════════════════════════════════════════════════════════
    Item {
        id: headerBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 68
        anchors.leftMargin: 20
        anchors.rightMargin: 20

        Row {
            id: titleRow
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            Image {
                width: 34; height: 34
                anchors.verticalCenter: parent.verticalCenter
                source: "qrc:/VoltaApp/icons/maintenance.svg"
                sourceSize: Qt.size(96, 96)
                fillMode: Image.PreserveAspectFit
                smooth: true
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                Text {
                    text: qsTr("Maintenance")
                    color: root.txt
                    font.pixelSize: 21
                    font.weight: Font.DemiBold
                }
                Text {
                    text: Maintenance.vehicleName
                    color: root.txtSub
                    font.pixelSize: 12
                }
            }
        }

        // Right action pills: Reminder window + Odometer
        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            // Reminder threshold pill
            Rectangle {
                height: 44
                width: remRow.implicitWidth + 24
                radius: 10
                color: remMa.pressed ? root.bgCard2 : root.bgCard
                border.color: root.brd; border.width: 1

                Row {
                    id: remRow
                    anchors.centerIn: parent
                    spacing: 6
                    Text {
                        text: qsTr("Alert ≤")
                        color: root.txtSub
                        font.pixelSize: 13
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: root.fmtNum(Maintenance.reminderThresholdMiles) + " mi"
                        color: root.txt
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    id: remMa
                    anchors.fill: parent
                    onClicked: root.openReminderModal()
                }
            }

            // Odometer pill
            Rectangle {
                height: 44
                width: odoRow.implicitWidth + 26
                radius: 10
                readonly property bool unset: (Maintenance.odometerMiles || 0) <= 0
                color: odoMa.pressed
                       ? Qt.darker(unset ? root.accent : root.bgCard2, 1.15)
                       : (unset ? root.accent : root.bgCard)
                border.color: unset ? root.accent : root.brd
                border.width: 1

                Row {
                    id: odoRow
                    anchors.centerIn: parent
                    spacing: 8
                    Text {
                        text: (Maintenance.odometerMiles || 0) > 0
                              ? (qsTr("ODO ") + root.fmtNum(Maintenance.odometerMiles) + " mi")
                              : qsTr("Set Odometer")
                        color: ((Maintenance.odometerMiles || 0) <= 0) ? "#FFFFFF" : root.txt
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Rectangle {
                        visible: (Maintenance.odometerMiles || 0) > 0 && Maintenance.autoTrackMileage
                        width: autoTxt.implicitWidth + 10; height: 18; radius: 9
                        color: Qt.rgba(root.okCol.r, root.okCol.g, root.okCol.b, 0.2)
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            id: autoTxt
                            anchors.centerIn: parent
                            text: "AUTO"
                            color: root.okCol
                            font.pixelSize: 10
                            font.weight: Font.Bold
                        }
                    }
                }
                MouseArea {
                    id: odoMa
                    anchors.fill: parent
                    onClicked: root.openOdoModal()
                }
            }
        }
    }

    Rectangle {
        id: headerDiv
        anchors.top: headerBar.bottom
        anchors.left: parent.left; anchors.right: parent.right
        height: 1; color: root.brd; opacity: 0.6
    }

    // ══════════════════════════════════════════════════════════════════════════
    // MAIN SCROLLABLE CONTENT
    // ══════════════════════════════════════════════════════════════════════════
    Flickable {
        id: mainScroll
        anchors.top: headerDiv.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentWidth: width
        contentHeight: bodyCol.height + 32
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: bodyCol
            anchors.left: parent.left; anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 20
            spacing: 14

            // ── Status / Onboarding Banner ──
            Rectangle {
                id: summaryBanner
                width: parent.width
                readonly property bool needOdo: (Maintenance.odometerMiles || 0) <= 0
                readonly property bool hasOverdue: Maintenance.overdueCount > 0
                readonly property bool hasDueSoon: Maintenance.dueSoonCount > 0
                readonly property color bannerAccent: needOdo ? root.accent
                                                    : hasOverdue ? root.errCol
                                                    : hasDueSoon ? root.warnCol
                                                    : root.okCol
                height: bannerContent.implicitHeight + 24
                radius: 12
                color: Qt.rgba(bannerAccent.r, bannerAccent.g, bannerAccent.b, root.lightTheme ? 0.12 : 0.16)
                border.color: Qt.rgba(bannerAccent.r, bannerAccent.g, bannerAccent.b, 0.45)
                border.width: 1

                Row {
                    id: bannerContent
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 16; anchors.rightMargin: 16
                    spacing: 14

                    Rectangle {
                        width: 10; height: 10; radius: 5
                        color: summaryBanner.bannerAccent
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Column {
                        width: parent.width - 24 - (needOdoBtn.visible ? needOdoBtn.width + 14 : 0)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3

                        Text {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: root.txt
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                            text: summaryBanner.needOdo
                                  ? qsTr("Enter your current odometer & prior service history")
                                  : (Maintenance.alertCount > 0
                                     ? Maintenance.alertTitle
                                     : qsTr("All configured services are up to date"))
                        }
                        Text {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: root.txtSub
                            font.pixelSize: 13
                            text: summaryBanner.needOdo
                                  ? qsTr("Tap 'Set Odometer' above, then tap 'Edit' on each service below to enter the last service mileage and date from prior maintenance.")
                                  : (Maintenance.alertCount > 0
                                     ? Maintenance.alertSubtitle + "  •  " + qsTr("Reminder window: %1 mi").arg(root.fmtNum(Maintenance.reminderThresholdMiles))
                                     : qsTr("Reminders trigger automatically within %1 miles of any due service.").arg(root.fmtNum(Maintenance.reminderThresholdMiles)))
                        }
                    }

                    TouchBtn {
                        id: needOdoBtn
                        visible: summaryBanner.needOdo
                        width: 144; height: 40
                        anchors.verticalCenter: parent.verticalCenter
                        label: qsTr("Set Odometer")
                        fillCol: root.accent
                        textCol: "#FFFFFF"
                        onClicked: root.openOdoModal()
                    }
                }
            }

            // ── 5 Maintenance Service Cards ──
            Repeater {
                model: Maintenance.items

                Rectangle {
                    id: card
                    width: bodyCol.width
                    height: cardInner.implicitHeight + 28
                    radius: 14
                    color: root.bgCard
                    border.color: (modelData.status === "overdue" || modelData.status === "due_soon")
                                  ? Qt.rgba(root.statusColor(modelData.status).r,
                                            root.statusColor(modelData.status).g,
                                            root.statusColor(modelData.status).b, 0.55)
                                  : root.brd
                    border.width: (modelData.status === "overdue" || modelData.status === "due_soon") ? 1.5 : 1

                    Column {
                        id: cardInner
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 11

                        // Top row: icon + title + status badge
                        Row {
                            width: parent.width
                            spacing: 12

                            ServiceIcon {
                                category: modelData.category
                                tint: root.statusColor(modelData.status)
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Column {
                                width: parent.width - 44 - 12 - statusCol.width - 12
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2

                                Text {
                                    width: parent.width
                                    text: modelData.name
                                    color: root.txt
                                    font.pixelSize: 17
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                                Text {
                                    width: parent.width
                                    text: {
                                        var s = qsTr("Every %1 mi").arg(root.fmtNum(modelData.intervalMiles))
                                        if (modelData.intervalMonths > 0)
                                            s += "  ·  " + qsTr("%1 mo").arg(modelData.intervalMonths)
                                        return s
                                    }
                                    color: root.txtSub
                                    font.pixelSize: 13
                                }
                            }

                            Column {
                                id: statusCol
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 3

                                Rectangle {
                                    anchors.right: parent.right
                                    height: 24
                                    width: badgeTxt.implicitWidth + 18
                                    radius: 12
                                    readonly property color sc: root.statusColor(modelData.status)
                                    color: Qt.rgba(sc.r, sc.g, sc.b, root.lightTheme ? 0.16 : 0.22)

                                    Text {
                                        id: badgeTxt
                                        anchors.centerIn: parent
                                        text: root.statusBadgeLabel(modelData.status)
                                        color: parent.sc
                                        font.pixelSize: 11
                                        font.weight: Font.Bold
                                    }
                                }
                                Text {
                                    anchors.right: parent.right
                                    text: modelData.statusText
                                    color: modelData.status === "ok" ? root.txt : root.statusColor(modelData.status)
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        // Progress bar (visible when mileage baseline is available)
                        Rectangle {
                            visible: !!modelData.hasMileageBaseline
                            width: parent.width
                            height: 6
                            radius: 3
                            color: root.lightTheme ? "#DCDFE4" : "#34363C"

                            Rectangle {
                                height: parent.height
                                radius: 3
                                width: Math.max(6, parent.width * Math.max(0, Math.min(1, Number(modelData.progressPct) || 0)))
                                color: root.statusColor(modelData.status)
                                Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                            }
                        }

                        // Details row: Last Service & Next Due
                        Row {
                            width: parent.width
                            spacing: 16

                            Column {
                                width: (parent.width - 16) / 2
                                spacing: 2
                                Text {
                                    text: qsTr("LAST SERVICE")
                                    color: root.txtHint
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.letterSpacing: 0.6
                                }
                                Text {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    color: root.txt
                                    font.pixelSize: 13
                                    font.weight: Font.Medium
                                    text: modelData.hasLastService
                                          ? (root.fmtNum(modelData.lastServiceMiles) + " mi"
                                             + (modelData.lastServiceDate ? ("  ·  " + modelData.lastServiceDate) : ""))
                                          : qsTr("Not yet entered")
                                }
                            }

                            Column {
                                width: (parent.width - 16) / 2
                                spacing: 2
                                Text {
                                    text: qsTr("NEXT DUE")
                                    color: root.txtHint
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.letterSpacing: 0.6
                                }
                                Text {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    color: root.txt
                                    font.pixelSize: 13
                                    font.weight: Font.Medium
                                    text: modelData.hasLastService
                                          ? (root.fmtNum(modelData.nextDueMiles) + " mi"
                                             + (modelData.nextDueDate ? ("  ·  " + modelData.nextDueDate) : ""))
                                          : qsTr("Waiting for baseline")
                                }
                            }
                        }

                        // Optional notes preview
                        Text {
                            visible: (modelData.notes || "").length > 0
                            width: parent.width
                            text: qsTr("Notes: ") + modelData.notes
                            color: root.txtSub
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }

                        // Action Buttons Row
                        Row {
                            width: parent.width
                            spacing: 10
                            readonly property bool hasHist: (modelData.history || []).length > 0
                            readonly property int btnCount: hasHist ? 3 : 2
                            readonly property real btnW: (width - spacing * (btnCount - 1)) / btnCount

                            TouchBtn {
                                width: parent.btnW; height: 42
                                label: qsTr("Log Service Done")
                                fillCol: root.accent
                                textCol: "#FFFFFF"
                                onClicked: root.openLogModal(modelData)
                            }

                            TouchBtn {
                                width: parent.btnW; height: 42
                                label: modelData.hasLastService ? qsTr("Edit Schedule") : qsTr("Set Baseline")
                                fillCol: root.bgCard2
                                textCol: root.txt
                                borderCol: root.brd
                                onClicked: root.openEditModal(modelData)
                            }

                            TouchBtn {
                                visible: parent.hasHist
                                width: parent.btnW; height: 42
                                label: qsTr("History (%1)").arg((modelData.history || []).length)
                                fillCol: root.bgCard2
                                textCol: root.txtSub
                                borderCol: root.brd
                                onClicked: root.openHistoryModal(modelData)
                            }
                        }
                    }
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // MODAL BACKDROP
    // ══════════════════════════════════════════════════════════════════════════
    Rectangle {
        id: modalScrim
        anchors.fill: parent
        z: 40
        visible: root.activeModal !== "" || root.numPadOpen
        color: root.lightTheme ? "#66000000" : "#AA000000"

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (root.numPadOpen) root.numPadOpen = false
                else root.closeAllModals()
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // 1. ODOMETER EDITOR SHEET (built-in touch keypad + auto-track toggle)
    // ══════════════════════════════════════════════════════════════════════════
    Rectangle {
        visible: root.activeModal === "odo" && !root.numPadOpen
        z: 50
        anchors.centerIn: parent
        width: Math.min(parent.width - 36, 460)
        height: Math.min(parent.height - 28, odoCol.implicitHeight + 36)
        radius: 16
        color: root.bgModal
        border.color: root.brd; border.width: 1

        MouseArea { anchors.fill: parent } // keep taps inside sheet

        Flickable {
            anchors.fill: parent
            anchors.margins: 18
            contentWidth: width
            contentHeight: odoCol.implicitHeight
            clip: true

            Column {
                id: odoCol
                width: parent.width
                spacing: 12

                Row {
                    width: parent.width
                    Text {
                        text: qsTr("Current Odometer")
                        color: root.txt
                        font.pixelSize: 19; font.weight: Font.DemiBold
                        width: parent.width - 80
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    TouchBtn {
                        width: 76; height: 34
                        label: qsTr("Close")
                        onClicked: root.closeAllModals()
                    }
                }

                // Large numeric readout
                Rectangle {
                    width: parent.width; height: 58; radius: 12
                    color: root.bgCard
                    border.color: root.accent; border.width: 1.5
                    Text {
                        anchors.centerIn: parent
                        text: root.odoDigits.length > 0
                              ? (root.fmtNum(parseInt(root.odoDigits, 10)) + " mi")
                              : qsTr("0 mi")
                        color: root.txt
                        font.pixelSize: 28; font.weight: Font.Bold
                    }
                }

                // Touch keypad 3x4
                Grid {
                    width: parent.width
                    columns: 3
                    rowSpacing: 8; columnSpacing: 8
                    readonly property real kw: (width - 16) / 3

                    Repeater {
                        model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "Clear", "0", "⌫"]
                        TouchBtn {
                            width: parent.kw; height: 48
                            label: modelData
                            fontSize: (modelData === "Clear") ? 14 : 20
                            fillCol: (modelData === "Clear" || modelData === "⌫") ? root.bgCard : root.bgCard2
                            onClicked: {
                                if (modelData === "Clear") root.odoDigits = ""
                                else if (modelData === "⌫") root.odoDigits = root.odoDigits.slice(0, -1)
                                else if (root.odoDigits.length < 7) {
                                    var next = (root.odoDigits === "0" ? "" : root.odoDigits) + modelData
                                    if (parseInt(next, 10) <= 2000000) root.odoDigits = next
                                }
                            }
                        }
                    }
                }

                // Auto-track toggle row
                Rectangle {
                    width: parent.width; height: 54; radius: 12
                    color: root.bgCard
                    border.color: root.brd; border.width: 1

                    Row {
                        anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14
                        spacing: 12
                        Column {
                            width: parent.width - 66
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text {
                                text: qsTr("Auto-track mileage")
                                color: root.txt; font.pixelSize: 14; font.weight: Font.DemiBold
                            }
                            Text {
                                text: qsTr("Increment odometer automatically via CAN speed or GPS")
                                color: root.txtSub; font.pixelSize: 11; elide: Text.ElideRight; width: parent.width
                            }
                        }
                        Rectangle {
                            width: 52; height: 30; radius: 15
                            anchors.verticalCenter: parent.verticalCenter
                            color: Maintenance.autoTrackMileage ? root.okCol : root.bgCard2
                            Behavior on color { ColorAnimation { duration: 150 } }
                            Rectangle {
                                width: 24; height: 24; radius: 12; color: "#FFFFFF"
                                anchors.verticalCenter: parent.verticalCenter
                                x: Maintenance.autoTrackMileage ? parent.width - width - 3 : 3
                                Behavior on x { NumberAnimation { duration: 150 } }
                            }
                            MouseArea {
                                anchors.fill: parent; anchors.margins: -6
                                onClicked: Maintenance.setAutoTrackMileage(!Maintenance.autoTrackMileage)
                            }
                        }
                    }
                }

                Row {
                    width: parent.width; spacing: 10
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Cancel")
                        onClicked: root.closeAllModals()
                    }
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Save Odometer")
                        fillCol: root.accent; textCol: "#FFFFFF"
                        onClicked: {
                            var val = root.odoDigits.length > 0 ? parseInt(root.odoDigits, 10) : 0
                            Maintenance.setOdometer(val)
                            root.closeAllModals()
                        }
                    }
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // 2. REMINDER THRESHOLD SHEET
    // ══════════════════════════════════════════════════════════════════════════
    Rectangle {
        visible: root.activeModal === "reminder" && !root.numPadOpen
        z: 50
        anchors.centerIn: parent
        width: Math.min(parent.width - 36, 480)
        height: Math.min(parent.height - 28, remCol.implicitHeight + 36)
        radius: 16
        color: root.bgModal
        border.color: root.brd; border.width: 1

        MouseArea { anchors.fill: parent }

        Flickable {
            anchors.fill: parent; anchors.margins: 18
            contentWidth: width; contentHeight: remCol.implicitHeight; clip: true

            Column {
                id: remCol
                width: parent.width; spacing: 14

                Text {
                    text: qsTr("Upcoming Service Reminder")
                    color: root.txt; font.pixelSize: 19; font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width; wrapMode: Text.WordWrap
                    text: qsTr("Show a reminder when any tracked service is within this many miles of being due.")
                    color: root.txtSub; font.pixelSize: 13
                }

                // Stepper + tappable value
                Row {
                    width: parent.width; spacing: 10
                    TouchBtn {
                        width: 72; height: 54
                        label: "−50"
                        onClicked: root.reminderDraft = Math.max(10, root.reminderDraft - 50)
                    }
                    Rectangle {
                        width: parent.width - 164; height: 54; radius: 12
                        color: root.bgCard; border.color: root.accent; border.width: 1.5
                        Column {
                            anchors.centerIn: parent
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: root.fmtNum(root.reminderDraft) + " mi"
                                color: root.txt; font.pixelSize: 22; font.weight: Font.Bold
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: qsTr("Tap to enter custom miles")
                                color: root.txtHint; font.pixelSize: 10
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: root.openNumPad(qsTr("Reminder Window (miles)"), root.reminderDraft, "mi", 10000, function(v) {
                                root.reminderDraft = Math.max(10, Math.min(10000, v))
                            })
                        }
                    }
                    TouchBtn {
                        width: 72; height: 54
                        label: "+50"
                        onClicked: root.reminderDraft = Math.min(10000, root.reminderDraft + 50)
                    }
                }

                // Quick preset chips
                Row {
                    width: parent.width; spacing: 8
                    readonly property var presets: [100, 250, 500, 750, 1000]
                    readonly property real pw: (width - spacing * (presets.length - 1)) / presets.length
                    Repeater {
                        model: parent.presets
                        TouchBtn {
                            width: parent.pw; height: 42
                            label: root.fmtNum(modelData)
                            fillCol: root.reminderDraft === modelData ? root.accent : root.bgCard2
                            textCol: root.reminderDraft === modelData ? "#FFFFFF" : root.txt
                            onClicked: root.reminderDraft = modelData
                        }
                    }
                }

                Rectangle { width: parent.width; height: 1; color: root.brd; opacity: 0.6 }

                // Reset all intervals to platform defaults (2-tap confirm)
                TouchBtn {
                    width: parent.width; height: 42
                    label: root.resetConfirmArmed
                           ? qsTr("Tap again to reset all intervals to 2007 Tahoe defaults")
                           : qsTr("Reset All Intervals to Platform Defaults")
                    fillCol: root.resetConfirmArmed ? root.errCol : root.bgCard
                    textCol: root.resetConfirmArmed ? "#FFFFFF" : root.txtSub
                    borderCol: root.resetConfirmArmed ? root.errCol : root.brd
                    fontSize: 13
                    onClicked: {
                        if (!root.resetConfirmArmed) {
                            root.resetConfirmArmed = true
                        } else {
                            Maintenance.resetAllDefaults()
                            root.reminderDraft = 250
                            root.resetConfirmArmed = false
                        }
                    }
                }

                Row {
                    width: parent.width; spacing: 10
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Cancel")
                        onClicked: root.closeAllModals()
                    }
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Save Reminder")
                        fillCol: root.accent; textCol: "#FFFFFF"
                        onClicked: {
                            Maintenance.setReminderThreshold(root.reminderDraft)
                            root.closeAllModals()
                        }
                    }
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // 3. EDIT SERVICE / USED-VEHICLE BASELINE SHEET
    // ══════════════════════════════════════════════════════════════════════════
    Rectangle {
        visible: root.activeModal === "edit" && !root.numPadOpen
        z: 50
        anchors.centerIn: parent
        anchors.verticalCenterOffset: editNotesInput.activeFocus ? -Math.min(130, parent.height * 0.18) : 0
        Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        width: Math.min(parent.width - 32, 560)
        height: Math.min(parent.height - 24, editCol.implicitHeight + 36)
        radius: 16
        color: root.bgModal
        border.color: root.brd; border.width: 1

        MouseArea { anchors.fill: parent }

        Flickable {
            anchors.fill: parent; anchors.margins: 18
            contentWidth: width; contentHeight: editCol.implicitHeight + 8; clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: editCol
                width: parent.width; spacing: 12

                Row {
                    width: parent.width
                    Text {
                        text: root.editName
                        color: root.txt; font.pixelSize: 19; font.weight: Font.DemiBold
                        width: parent.width - 132
                        elide: Text.ElideRight
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    TouchBtn {
                        width: 128; height: 34
                        label: qsTr("Reset Default")
                        fontSize: 12
                        onClicked: {
                            var cur = root.findItemById(root.editId)
                            if (cur) {
                                root.editIntervalMiles = cur.defaultIntervalMiles
                                root.editIntervalMonths = cur.defaultIntervalMonths
                            }
                        }
                    }
                }

                // Platform default hint
                Rectangle {
                    visible: root.editHint.length > 0
                    width: parent.width; height: hintTxt.implicitHeight + 16; radius: 10
                    color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, root.lightTheme ? 0.10 : 0.14)
                    Text {
                        id: hintTxt
                        anchors.fill: parent; anchors.margins: 8
                        text: root.editHint
                        color: root.txtSub; font.pixelSize: 12; wrapMode: Text.WordWrap
                    }
                }

                // Mileage Interval
                Text { text: qsTr("SERVICE INTERVAL (MILES)"); color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold }
                Row {
                    width: parent.width; spacing: 8
                    readonly property int step: root.editIntervalMiles >= 15000 ? 5000 : 500
                    TouchBtn {
                        width: 78; height: 46
                        label: "−" + root.fmtNum(parent.step)
                        onClicked: root.editIntervalMiles = Math.max(500, root.editIntervalMiles - parent.step)
                    }
                    Rectangle {
                        width: parent.width - 172; height: 46; radius: 10
                        color: root.bgCard; border.color: root.brd; border.width: 1
                        Text {
                            anchors.centerIn: parent
                            text: root.fmtNum(root.editIntervalMiles) + " mi"
                            color: root.txt; font.pixelSize: 17; font.weight: Font.DemiBold
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: root.openNumPad(qsTr("Interval (miles)"), root.editIntervalMiles, "mi", 250000, function(v) {
                                root.editIntervalMiles = Math.max(100, Math.min(250000, v))
                            })
                        }
                    }
                    TouchBtn {
                        width: 78; height: 46
                        label: "+" + root.fmtNum(parent.step)
                        onClicked: root.editIntervalMiles = Math.min(250000, root.editIntervalMiles + parent.step)
                    }
                }

                // Time Interval (Months)
                Text { text: qsTr("TIME INTERVAL (OPTIONAL)"); color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold }
                Row {
                    width: parent.width; spacing: 6
                    readonly property var moOpts: [0, 6, 12, 24, 36, 48, 60]
                    readonly property real mw: (width - spacing * (moOpts.length - 1)) / moOpts.length
                    Repeater {
                        model: parent.moOpts
                        TouchBtn {
                            width: parent.mw; height: 40
                            fontSize: 12
                            label: modelData === 0 ? qsTr("Off") : (modelData + "m")
                            fillCol: root.editIntervalMonths === modelData ? root.accent : root.bgCard2
                            textCol: root.editIntervalMonths === modelData ? "#FFFFFF" : root.txt
                            onClicked: root.editIntervalMonths = modelData
                        }
                    }
                }

                Rectangle { width: parent.width; height: 1; color: root.brd; opacity: 0.6 }

                // Prior / Last Service toggle (for used vehicles)
                Row {
                    width: parent.width; spacing: 10
                    Column {
                        width: parent.width - 66
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            text: qsTr("Last Service Record")
                            color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold
                        }
                        Text {
                            text: qsTr("Enter mileage & date when this was last done")
                            color: root.txtSub; font.pixelSize: 12
                        }
                    }
                    Rectangle {
                        width: 52; height: 30; radius: 15
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.editHasLast ? root.okCol : root.bgCard2
                        Behavior on color { ColorAnimation { duration: 150 } }
                        Rectangle {
                            width: 24; height: 24; radius: 12; color: "#FFFFFF"
                            anchors.verticalCenter: parent.verticalCenter
                            x: root.editHasLast ? parent.width - width - 3 : 3
                            Behavior on x { NumberAnimation { duration: 150 } }
                        }
                        MouseArea {
                            anchors.fill: parent; anchors.margins: -6
                            onClicked: root.editHasLast = !root.editHasLast
                        }
                    }
                }

                // Last Service Mileage
                Column {
                    visible: root.editHasLast
                    width: parent.width; spacing: 10

                    Text { text: qsTr("LAST SERVICE MILEAGE"); color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold }
                    Row {
                        width: parent.width; spacing: 8
                        Rectangle {
                            width: parent.width - 148; height: 46; radius: 10
                            color: root.bgCard; border.color: root.accent; border.width: 1.5
                            Text {
                                anchors.centerIn: parent
                                text: root.fmtNum(root.editLastMiles) + " mi"
                                color: root.txt; font.pixelSize: 17; font.weight: Font.DemiBold
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: root.openNumPad(qsTr("Last Service Mileage"), root.editLastMiles, "mi", 2000000, function(v) {
                                    root.editLastMiles = v
                                })
                            }
                        }
                        TouchBtn {
                            width: 140; height: 46
                            label: qsTr("Use Current Odo")
                            fontSize: 13
                            onClicked: root.editLastMiles = Math.round(Maintenance.odometerMiles || 0)
                        }
                    }

                    // Last Service Date (touch-friendly Y/M/D steppers)
                    Row {
                        width: parent.width
                        Text {
                            text: qsTr("LAST SERVICE DATE")
                            color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold
                            width: parent.width - 156
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        TouchBtn {
                            width: 74; height: 32; fontSize: 12
                            label: qsTr("Today")
                            onClicked: {
                                var t = root.parseDateParts(Maintenance.todayIso())
                                root.editDateY = t.y; root.editDateM = t.m; root.editDateD = t.d
                                root.editHasDate = true
                            }
                        }
                        Item { width: 6; height: 1 }
                        TouchBtn {
                            width: 74; height: 32; fontSize: 12
                            label: root.editHasDate ? qsTr("Clear") : qsTr("Set")
                            onClicked: root.editHasDate = !root.editHasDate
                        }
                    }

                    Row {
                        visible: root.editHasDate
                        width: parent.width; spacing: 8
                        readonly property real cw: (width - 16) / 3

                        // Year stepper
                        Rectangle {
                            width: parent.cw; height: 44; radius: 10; color: root.bgCard; border.color: root.brd; border.width: 1
                            TouchBtn { anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "−"; fillCol: "transparent"; onClicked: root.editDateY = Math.max(1990, root.editDateY - 1) }
                            Text { anchors.centerIn: parent; text: String(root.editDateY); color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold }
                            TouchBtn { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "+"; fillCol: "transparent"; onClicked: root.editDateY = Math.min(2040, root.editDateY + 1) }
                        }
                        // Month stepper
                        Rectangle {
                            width: parent.cw; height: 44; radius: 10; color: root.bgCard; border.color: root.brd; border.width: 1
                            TouchBtn { anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "−"; fillCol: "transparent"; onClicked: { root.editDateM = root.editDateM <= 1 ? 12 : root.editDateM - 1; root.editDateD = Math.min(root.editDateD, root.daysInMonth(root.editDateY, root.editDateM)) } }
                            Text { anchors.centerIn: parent; text: "M " + String(root.editDateM).padStart(2, "0"); color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold }
                            TouchBtn { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "+"; fillCol: "transparent"; onClicked: { root.editDateM = root.editDateM >= 12 ? 1 : root.editDateM + 1; root.editDateD = Math.min(root.editDateD, root.daysInMonth(root.editDateY, root.editDateM)) } }
                        }
                        // Day stepper
                        Rectangle {
                            width: parent.cw; height: 44; radius: 10; color: root.bgCard; border.color: root.brd; border.width: 1
                            TouchBtn { anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "−"; fillCol: "transparent"; onClicked: { var md = root.daysInMonth(root.editDateY, root.editDateM); root.editDateD = root.editDateD <= 1 ? md : root.editDateD - 1 } }
                            Text { anchors.centerIn: parent; text: "D " + String(root.editDateD).padStart(2, "0"); color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold }
                            TouchBtn { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "+"; fillCol: "transparent"; onClicked: { var md = root.daysInMonth(root.editDateY, root.editDateM); root.editDateD = root.editDateD >= md ? 1 : root.editDateD + 1 } }
                        }
                    }
                }

                // Notes field (triggers VoltaInputPanel on focus)
                Text { text: qsTr("NOTES (OIL GRADE, FILTER, SHOP)"); color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold }
                Rectangle {
                    width: parent.width; height: 44; radius: 10
                    color: root.bgCard
                    border.color: editNotesInput.activeFocus ? root.accent : root.brd
                    border.width: editNotesInput.activeFocus ? 1.5 : 1

                    TextInput {
                        id: editNotesInput
                        anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        color: root.txt
                        font.pixelSize: 14
                        selectByMouse: true
                        onTextChanged: root.editNotes = text
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("e.g. Mobil 1 5W-30 + ACDelco PF48")
                            color: root.txtHint
                            font.pixelSize: 13
                            visible: editNotesInput.text.length === 0
                        }
                    }
                }

                Row {
                    width: parent.width; spacing: 10
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Cancel")
                        onClicked: { editNotesInput.focus = false; root.closeAllModals() }
                    }
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Save Changes")
                        fillCol: root.accent; textCol: "#FFFFFF"
                        onClicked: {
                            editNotesInput.focus = false
                            var dateStr = (root.editHasLast && root.editHasDate)
                                          ? root.formatIsoDate(root.editDateY, root.editDateM, root.editDateD)
                                          : ""
                            Maintenance.updateItem(root.editId,
                                                   root.editIntervalMiles,
                                                   root.editIntervalMonths,
                                                   root.editHasLast,
                                                   root.editLastMiles,
                                                   dateStr,
                                                   root.editNotes)
                            root.closeAllModals()
                        }
                    }
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // 4. LOG SERVICE DONE SHEET
    // ══════════════════════════════════════════════════════════════════════════
    Rectangle {
        visible: root.activeModal === "log" && !root.numPadOpen
        z: 50
        anchors.centerIn: parent
        anchors.verticalCenterOffset: logNotesInput.activeFocus ? -Math.min(130, parent.height * 0.18) : 0
        Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        width: Math.min(parent.width - 36, 500)
        height: Math.min(parent.height - 28, logCol.implicitHeight + 36)
        radius: 16
        color: root.bgModal
        border.color: root.brd; border.width: 1

        MouseArea { anchors.fill: parent }

        Flickable {
            anchors.fill: parent; anchors.margins: 18
            contentWidth: width; contentHeight: logCol.implicitHeight + 8; clip: true

            Column {
                id: logCol
                width: parent.width; spacing: 12

                Text {
                    text: qsTr("Log Service: ") + root.logName
                    color: root.txt; font.pixelSize: 19; font.weight: Font.DemiBold
                    width: parent.width; elide: Text.ElideRight
                }

                Text { text: qsTr("MILEAGE AT SERVICE"); color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold }
                Rectangle {
                    width: parent.width; height: 50; radius: 10
                    color: root.bgCard; border.color: root.accent; border.width: 1.5
                    Text {
                        anchors.centerIn: parent
                        text: root.fmtNum(root.logMiles) + " mi"
                        color: root.txt; font.pixelSize: 20; font.weight: Font.Bold
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.openNumPad(qsTr("Service Mileage"), root.logMiles, "mi", 2000000, function(v) {
                            root.logMiles = v
                        })
                    }
                }

                Text { text: qsTr("SERVICE DATE"); color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold }
                Row {
                    width: parent.width; spacing: 8
                    readonly property real cw: (width - 16) / 3
                    Rectangle {
                        width: parent.cw; height: 44; radius: 10; color: root.bgCard; border.color: root.brd; border.width: 1
                        TouchBtn { anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "−"; fillCol: "transparent"; onClicked: root.logDateY = Math.max(1990, root.logDateY - 1) }
                        Text { anchors.centerIn: parent; text: String(root.logDateY); color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold }
                        TouchBtn { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "+"; fillCol: "transparent"; onClicked: root.logDateY = Math.min(2040, root.logDateY + 1) }
                    }
                    Rectangle {
                        width: parent.cw; height: 44; radius: 10; color: root.bgCard; border.color: root.brd; border.width: 1
                        TouchBtn { anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "−"; fillCol: "transparent"; onClicked: { root.logDateM = root.logDateM <= 1 ? 12 : root.logDateM - 1; root.logDateD = Math.min(root.logDateD, root.daysInMonth(root.logDateY, root.logDateM)) } }
                        Text { anchors.centerIn: parent; text: "M " + String(root.logDateM).padStart(2, "0"); color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold }
                        TouchBtn { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "+"; fillCol: "transparent"; onClicked: { root.logDateM = root.logDateM >= 12 ? 1 : root.logDateM + 1; root.logDateD = Math.min(root.logDateD, root.daysInMonth(root.logDateY, root.logDateM)) } }
                    }
                    Rectangle {
                        width: parent.cw; height: 44; radius: 10; color: root.bgCard; border.color: root.brd; border.width: 1
                        TouchBtn { anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "−"; fillCol: "transparent"; onClicked: { var md = root.daysInMonth(root.logDateY, root.logDateM); root.logDateD = root.logDateD <= 1 ? md : root.logDateD - 1 } }
                        Text { anchors.centerIn: parent; text: "D " + String(root.logDateD).padStart(2, "0"); color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold }
                        TouchBtn { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 42; label: "+"; fillCol: "transparent"; onClicked: { var md = root.daysInMonth(root.logDateY, root.logDateM); root.logDateD = root.logDateD >= md ? 1 : root.logDateD + 1 } }
                    }
                }

                Text { text: qsTr("NOTES (OPTIONAL)"); color: root.txtHint; font.pixelSize: 11; font.weight: Font.Bold }
                Rectangle {
                    width: parent.width; height: 44; radius: 10
                    color: root.bgCard
                    border.color: logNotesInput.activeFocus ? root.accent : root.brd
                    border.width: logNotesInput.activeFocus ? 1.5 : 1

                    TextInput {
                        id: logNotesInput
                        anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        color: root.txt; font.pixelSize: 14
                        selectByMouse: true
                        onTextChanged: root.logNotes = text
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Parts used, brand, or shop name")
                            color: root.txtHint; font.pixelSize: 13
                            visible: logNotesInput.text.length === 0
                        }
                    }
                }

                Row {
                    width: parent.width; spacing: 10
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Cancel")
                        onClicked: { logNotesInput.focus = false; root.closeAllModals() }
                    }
                    TouchBtn {
                        width: (parent.width - 10) / 2; height: 46
                        label: qsTr("Confirm Done")
                        fillCol: root.okCol; textCol: "#FFFFFF"
                        onClicked: {
                            logNotesInput.focus = false
                            Maintenance.logServiceDone(root.logId,
                                                       root.logMiles,
                                                       root.formatIsoDate(root.logDateY, root.logDateM, root.logDateD),
                                                       root.logNotes)
                            root.closeAllModals()
                        }
                    }
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // 5. SERVICE HISTORY SHEET
    // ══════════════════════════════════════════════════════════════════════════
    Rectangle {
        id: historySheet
        visible: root.activeModal === "history" && !root.numPadOpen
        z: 50
        anchors.centerIn: parent
        width: Math.min(parent.width - 36, 520)
        height: Math.min(parent.height - 28, 460)
        radius: 16
        color: root.bgModal
        border.color: root.brd; border.width: 1

        MouseArea { anchors.fill: parent }

        readonly property var histItem: root.findItemById(root.historyId)
        readonly property var histEntries: histItem ? (histItem.history || []) : []

        Column {
            anchors.fill: parent; anchors.margins: 18; spacing: 12

            Row {
                width: parent.width
                Text {
                    text: root.historyName + " — " + qsTr("History")
                    color: root.txt; font.pixelSize: 18; font.weight: Font.DemiBold
                    width: parent.width - 80; elide: Text.ElideRight
                    anchors.verticalCenter: parent.verticalCenter
                }
                TouchBtn {
                    width: 76; height: 34; label: qsTr("Close")
                    onClicked: root.closeAllModals()
                }
            }

            ListView {
                width: parent.width
                height: parent.height - 52
                clip: true
                spacing: 8
                boundsBehavior: Flickable.StopAtBounds
                model: historySheet.histEntries

                delegate: Rectangle {
                    width: ListView.view.width
                    height: hRow.implicitHeight + 20
                    radius: 10
                    color: root.bgCard
                    border.color: root.brd; border.width: 1

                    Row {
                        id: hRow
                        anchors.fill: parent; anchors.margins: 10; spacing: 10
                        Column {
                            width: parent.width - 78
                            spacing: 2
                            Text {
                                text: root.fmtNum(modelData.miles) + " mi" + (modelData.date ? ("  ·  " + modelData.date) : "")
                                color: root.txt; font.pixelSize: 15; font.weight: Font.DemiBold
                            }
                            Text {
                                visible: (modelData.notes || "").length > 0
                                text: modelData.notes || ""
                                color: root.txtSub; font.pixelSize: 12; wrapMode: Text.WordWrap; width: parent.width
                            }
                        }
                        TouchBtn {
                            width: 68; height: 36; fontSize: 12
                            anchors.verticalCenter: parent.verticalCenter
                            label: qsTr("Delete")
                            fillCol: Qt.rgba(root.errCol.r, root.errCol.g, root.errCol.b, 0.16)
                            textCol: root.errCol
                            onClicked: Maintenance.deleteHistoryEntry(root.historyId, index)
                        }
                    }
                }
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    // 6. SHARED TOUCH NUMERIC KEYPAD OVERLAY
    // ══════════════════════════════════════════════════════════════════════════
    Rectangle {
        visible: root.numPadOpen
        z: 60
        anchors.centerIn: parent
        width: Math.min(parent.width - 36, 400)
        height: Math.min(parent.height - 28, npCol.implicitHeight + 36)
        radius: 16
        color: root.bgModal
        border.color: root.accent; border.width: 1.5

        MouseArea { anchors.fill: parent }

        Column {
            id: npCol
            anchors.left: parent.left; anchors.right: parent.right
            anchors.top: parent.top; anchors.margins: 18
            spacing: 12

            Text {
                text: root.numPadTitle
                color: root.txt; font.pixelSize: 17; font.weight: Font.DemiBold
                width: parent.width; elide: Text.ElideRight
            }

            Rectangle {
                width: parent.width; height: 54; radius: 12
                color: root.bgCard; border.color: root.brd; border.width: 1
                Text {
                    anchors.centerIn: parent
                    text: (root.numPadValue.length > 0 ? root.fmtNum(parseInt(root.numPadValue, 10)) : "0")
                          + " " + root.numPadUnit
                    color: root.txt; font.pixelSize: 26; font.weight: Font.Bold
                }
            }

            Grid {
                width: parent.width
                columns: 3; rowSpacing: 8; columnSpacing: 8
                readonly property real kw: (width - 16) / 3

                Repeater {
                    model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "Clear", "0", "⌫"]
                    TouchBtn {
                        width: parent.kw; height: 48
                        label: modelData
                        fontSize: (modelData === "Clear") ? 14 : 20
                        fillCol: (modelData === "Clear" || modelData === "⌫") ? root.bgCard : root.bgCard2
                        onClicked: {
                            if (modelData === "Clear") root.numPadValue = ""
                            else if (modelData === "⌫") root.numPadValue = root.numPadValue.slice(0, -1)
                            else if (root.numPadValue.length < 7) {
                                var next = (root.numPadValue === "0" ? "" : root.numPadValue) + modelData
                                if (parseInt(next, 10) <= root.numPadMaxVal) root.numPadValue = next
                            }
                        }
                    }
                }
            }

            Row {
                width: parent.width; spacing: 10
                TouchBtn {
                    width: (parent.width - 10) / 2; height: 46
                    label: qsTr("Cancel")
                    onClicked: root.numPadOpen = false
                }
                TouchBtn {
                    width: (parent.width - 10) / 2; height: 46
                    label: qsTr("Apply")
                    fillCol: root.accent; textCol: "#FFFFFF"
                    onClicked: {
                        var v = root.numPadValue.length > 0 ? parseInt(root.numPadValue, 10) : 0
                        var cb = root.numPadCallback
                        root.numPadOpen = false
                        if (cb) cb(v)
                    }
                }
            }
        }
    }
}
