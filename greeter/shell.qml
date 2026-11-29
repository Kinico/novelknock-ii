//@ pragma UseQApplication
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_WAYLAND_DISABLE_WINDOWDECORATION=1
// NovelKnock login screen: illogical-impulse's lock screen look, as a real login screen (greetd).
// Runs before you log in, inside the small "cage" compositor, as the greeter user.
// Preview it from your desktop (it will not log anyone in):  qs -p /etc/greetd/nk-greeter/shell.qml
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Greetd

ShellRoot {
    id: root

    readonly property string dir: Qt.resolvedUrl(".").toString().replace("file://", "").replace(/\/$/, "")
    readonly property bool preview: !Greetd.available

    // ---------- Colors and fonts (copied from your rice by greeter-setup.sh) ----------
    property var c: ({})
    property var fonts: ({})
    function col(key, fallback) {
        return c[key] ?? fallback;
    }
    readonly property color surface: col("surface_container_low", "#1d1b20")
    readonly property color surfaceHigh: col("surface_container_high", "#2b2930")
    readonly property color onSurface: col("on_surface", "#e6e1e5")
    readonly property color onSurfaceVariant: col("on_surface_variant", "#cac4d0")
    readonly property color primary: col("primary", "#d0bcff")
    readonly property color onPrimary: col("on_primary", "#381e72")
    readonly property color secondary: col("secondary", "#ccc2dc")
    readonly property color tertiary: col("tertiary", "#efb8c8")
    readonly property color secondaryContainer: col("secondary_container", "#4a4458")
    readonly property color error: col("error", "#f2b8b5")
    readonly property string fontMain: fonts.main ?? "Rubik"
    readonly property string fontTitle: fonts.title ?? fontMain
    readonly property string fontIcon: "Material Symbols Rounded"

    FileView {
        path: root.dir + "/colors.json"
        onLoaded: {
            try { root.c = JSON.parse(text()); } catch (e) {}
        }
    }
    FileView {
        path: root.dir + "/fonts.json"
        onLoaded: {
            try { root.fonts = JSON.parse(text()); } catch (e) {}
        }
    }

    // ---------- Users and sessions ----------
    property var users: []
    property int userIndex: 0
    readonly property string user: users.length > 0 ? users[userIndex] : ""
    property var sessions: [] // [{name, exec}]
    property int sessionIndex: 0
    readonly property var session: sessions.length > 0 ? sessions[sessionIndex] : ({ name: "Hyprland", exec: "Hyprland" })

    Process {
        running: true
        command: ["sh", "-c", "cat " + root.dir + "/user 2>/dev/null; awk -F: '$3>=1000 && $3<60000 && $7 !~ /nologin|false/ {print $1}' /etc/passwd"]
        stdout: StdioCollector {
            onStreamFinished: {
                const list = [];
                for (const u of text.split("\n").map(s => s.trim()).filter(s => s.length > 0))
                    if (!list.includes(u)) list.push(u);
                root.users = list;
            }
        }
    }
    Process {
        running: true
        command: ["sh", "-c", "for f in /usr/share/wayland-sessions/*.desktop; do n=$(grep -m1 '^Name=' \"$f\" | cut -d= -f2-); e=$(grep -m1 '^Exec=' \"$f\" | cut -d= -f2-); echo \"$(basename \"$f\")|$n|$e\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const list = text.split("\n").filter(l => l.split("|").length >= 3).map(l => {
                    const p = l.split("|");
                    return { file: p[0], name: p[1], exec: p.slice(2).join("|").replace(/%[a-zA-Z]/g, "").trim() };
                });
                // Hyprland first (the plain one, not the uwsm one)
                list.sort((a, b) => score(b) - score(a));
                function score(s) {
                    const f = s.file.toLowerCase();
                    return (f === "hyprland.desktop" ? 3 : f.includes("hyprland") && !f.includes("uwsm") ? 2 : f.includes("hyprland") ? 1 : 0);
                }
                root.sessions = list;
            }
        }
    }

    // ---------- Logging in ----------
    property string password: ""
    property string status: ""
    property bool failed: false
    property bool busy: false
    property bool sentPassword: false
    signal shake()

    // Fingerprint: the reader listens as soon as the screen shows (laptop). Typing a password and
    // pressing Enter still works: it drops a flag file so PAM skips the reader and asks for the password.
    property bool hasFp: false
    property bool fpMode: false      // a session is open with the reader listening
    property bool promptOpen: false  // PAM is waiting for a password
    property real fpStarted: 0
    property bool fpBad: false
    Timer { id: fpBadOff; interval: 900; onTriggered: root.fpBad = false }
    Process {
        running: !root.preview
        command: ["sh", "-c", "[ -e /usr/lib/security/pam_fprintd.so ] && grep -q pam_fprintd /etc/pam.d/greetd && echo yes"]
        stdout: StdioCollector {
            onStreamFinished: { root.hasFp = text.trim() === "yes"; fpRestart.restart(); }
        }
    }
    onUserChanged: fpRestart.restart()
    Timer { id: fpRestart; interval: 400; onTriggered: root.startFp() }
    function startFp() {
        if (root.preview || !root.hasFp || root.user === "" || root.busy) return;
        if (root.fpMode || root.promptOpen) {
            Greetd.cancelSession();
            root.fpMode = false;
            root.promptOpen = false;
            fpRestart.restart();
            return;
        }
        root.fpMode = true;
        root.sentPassword = false;
        root.fpStarted = Date.now();
        Greetd.createSession(root.user);
    }
    Process {
        id: pwFlag
        command: ["touch", "/var/lib/nk-greeter/pw-mode"]
        onExited: pwStart.restart()
    }
    Timer {
        id: pwStart
        interval: 300
        onTriggered: { root.sentPassword = false; Greetd.createSession(root.user); }
    }

    function login() {
        if (root.busy || root.user === "") return;
        root.failed = false;
        if (root.preview) {
            root.status = `Preview: would start ${root.session.name} as ${root.user}`;
            previewQuit.restart();
            return;
        }
        root.busy = true;
        root.status = "";
        if (root.promptOpen) {            // PAM is already asking for the password
            root.promptOpen = false;
            root.sentPassword = true;
            Greetd.respond(root.password);
        } else if (root.fpMode) {         // reader is listening: switch to password
            root.fpMode = false;
            Greetd.cancelSession();
            pwFlag.running = true;
        } else {
            root.sentPassword = false;
            Greetd.createSession(root.user);
        }
    }
    Timer {
        id: previewQuit
        interval: 1800
        onTriggered: Qt.quit()
    }

    Connections {
        target: Greetd
        function onAuthMessage(message, error, responseRequired, echoResponse) {
            if (responseRequired) {
                if (root.fpMode) {
                    // the reader gave up (or there is none): now PAM wants the password
                    root.fpMode = false;
                    root.promptOpen = true;
                    // reader timed out with nothing typed: listen again
                    if (root.password.length === 0 && Date.now() - root.fpStarted > 5000) fpRestart.restart();
                } else if (!root.sentPassword) {
                    root.sentPassword = true;
                    Greetd.respond(root.password);
                } else {
                    // a second question (rare): show it and wait for the next Enter
                    root.status = message;
                    Greetd.cancelSession();
                    root.busy = false;
                }
            } else {
                if (/finger|swipe|reader/i.test(message)) {
                    // fingerprint messages: no text, the icon says it. A bad touch flashes it red.
                    if (error || /fail|no match|not match|again/i.test(message)) { root.fpBad = true; fpBadOff.restart(); root.shake(); }
                } else if (message.length > 0) root.status = message;
                Greetd.respond("");
            }
        }
        function onAuthFailure(message) {
            root.busy = false;
            root.fpMode = false;
            root.promptOpen = false;
            root.failed = true;
            root.password = "";
            root.status = "";
            root.shake();
            fpRestart.restart();
        }
        function onError(error) {
            root.busy = false;
            root.fpMode = false;
            root.promptOpen = false;
            root.status = String(error);
            Greetd.cancelSession();
            fpRestart.restart();
        }
        function onReadyToLaunch() {
            root.status = `Starting ${root.session.name}...`;
            Greetd.launch(root.session.exec.split(" ").filter(s => s.length > 0), [], true);
        }
    }

    // ---------- Window: a full screen surface in preview, a plain window under cage ----------
    Loader {
        active: root.preview
        sourceComponent: PanelWindow {
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
            WlrLayershell.namespace: "nk-greeter-preview"
            color: "black"
            LoginView { anchors.fill: parent }
        }
    }
    Loader {
        active: !root.preview
        sourceComponent: FloatingWindow {
            color: "black"
            LoginView { anchors.fill: parent }
        }
    }

    // ---------- The screen itself ----------
    component NkIcon: Text {
        font.family: root.fontIcon
        font.pixelSize: 22
        color: root.onSurfaceVariant
        renderType: Text.NativeRendering
    }
    component NkLabel: Text {
        font.family: root.fontMain
        color: root.onSurfaceVariant
        renderType: Text.NativeRendering
    }
    component NkPill: Rectangle {
        default property alias content: row.data
        implicitHeight: 56
        implicitWidth: row.implicitWidth + 16
        radius: height / 2
        color: root.surface
        RowLayout {
            id: row
            anchors.centerIn: parent
            spacing: 4
        }
    }
    component NkRoundButton: Rectangle {
        id: rb
        property string icon
        property bool highlighted: false
        signal clicked()
        implicitWidth: 44
        implicitHeight: 44
        radius: 22
        color: highlighted ? root.primary : (rbMouse.containsMouse ? root.surfaceHigh : "transparent")
        Behavior on color { ColorAnimation { duration: 150 } }
        NkIcon {
            anchors.centerIn: parent
            text: rb.icon
            color: rb.highlighted ? root.onPrimary : root.onSurfaceVariant
        }
        MouseArea {
            id: rbMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: rb.clicked()
        }
    }

    component LoginView: Item {
        id: view
        focus: true
        Keys.onEscapePressed: {
            if (root.preview) Qt.quit();
            else { root.password = ""; root.failed = false; }
        }

        // Wallpaper, sharp like ii's lock screen (no blur, no clock)
        Image {
            id: wall
            anchors.fill: parent
            source: "file://" + root.dir + "/background"
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 2560
        }

        // Battery (laptops only), shown in the right toolbar like ii
        property int batPct: -1
        property bool batCharging: false
        Process {
            id: batProc
            running: true
            command: ["sh", "-c", "for b in /sys/class/power_supply/BAT*; do [ -e \"$b/capacity\" ] && echo \"$(cat $b/capacity) $(cat $b/status)\" && break; done"]
            stdout: StdioCollector {
                onStreamFinished: {
                    const p = text.trim().split(" ");
                    if (p.length >= 2) { view.batPct = parseInt(p[0]); view.batCharging = p[1] === "Charging" || p[1] === "Full"; }
                }
            }
        }
        Timer { interval: 30000; repeat: true; running: true; onTriggered: batProc.running = true }

        // Status line above the toolbars (fingerprint prompts, errors, preview note)
        NkLabel {
            anchors {
                horizontalCenter: parent.horizontalCenter
                bottom: toolbars.top
                bottomMargin: 14
            }
            text: root.status
            visible: text.length > 0
            color: root.onSurface
            font.pixelSize: 14
            layer.enabled: true
            layer.effect: DropShadow { radius: 10; samples: 15; color: Qt.rgba(0, 0, 0, 0.5) }
        }

        // The three toolbars, same layout as ii's lock screen
        RowLayout {
            id: toolbars
            anchors {
                horizontalCenter: parent.horizontalCenter
                bottom: parent.bottom
                bottomMargin: 24
            }
            spacing: 10
            opacity: 0
            scale: 0.9
            Component.onCompleted: { opacity = 1; scale = 1; }
            Behavior on opacity { NumberAnimation { duration: 300 } }
            Behavior on scale { NumberAnimation { duration: 400; easing.type: Easing.OutBack } }

            // Left: user and session (click to switch)
            NkPill {
                Item { implicitWidth: 6 }
                NkIcon { text: "account_circle"; font.pixelSize: 24 }
                NkLabel {
                    text: root.user
                    font.pixelSize: 15
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: root.users.length > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (root.users.length > 1) root.userIndex = (root.userIndex + 1) % root.users.length
                    }
                }
                Item { implicitWidth: 8 }
                NkIcon { text: "desktop_windows"; font.pixelSize: 20 }
                NkLabel {
                    text: root.session.name
                    font.pixelSize: 13
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: root.sessions.length > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (root.sessions.length > 1) root.sessionIndex = (root.sessionIndex + 1) % root.sessions.length
                    }
                }
                Item { implicitWidth: 10 }
            }

            // Middle: password
            NkPill {
                id: mid
                Item { implicitWidth: 4 }
                // Fingerprint icon, like ii's lock screen: shows while the reader is listening
                NkIcon {
                    visible: root.fpMode
                    Layout.leftMargin: 6
                    Layout.rightMargin: 2
                    Layout.alignment: Qt.AlignVCenter
                    text: "fingerprint"
                    font.pixelSize: 34
                    font.variableAxes: ({ "FILL": 1 })
                    color: root.fpBad ? root.error : root.onSurfaceVariant
                    Behavior on color { ColorAnimation { duration: 150 } }
                }
                Rectangle {
                    implicitWidth: 300
                    implicitHeight: 44
                    radius: 22
                    color: root.surfaceHigh
                    TextField {
                        id: field
                        anchors.fill: parent
                        leftPadding: 18
                        rightPadding: 18
                        focus: true
                        echoMode: TextInput.Password
                        passwordCharacter: "•"
                        enabled: !root.busy
                        text: root.password
                        onTextChanged: root.password = text
                        onAccepted: root.login()
                        color: "transparent" // the colorful shapes below are drawn instead of dots
                        selectionColor: "transparent"
                        selectedTextColor: "transparent"
                        cursorVisible: false
                        font.family: root.fontMain
                        font.pixelSize: 15
                        verticalAlignment: TextInput.AlignVCenter
                        background: null
                        Component.onCompleted: forceActiveFocus()
                        Connections {
                            target: root
                            function onPasswordChanged() {
                                if (field.text !== root.password) field.text = root.password;
                            }
                        }
                    }
                    // ii's colorful password shapes: one Material shape per character, popping in
                    Flickable {
                        id: shapesView
                        anchors {
                            fill: parent
                            leftMargin: 16
                            rightMargin: 16
                        }
                        clip: true
                        interactive: false
                        contentWidth: shapesRow.implicitWidth
                        contentX: Math.max(contentWidth - width, 0)
                        Behavior on contentX { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        Row {
                            id: shapesRow
                            anchors.verticalCenter: parent.verticalCenter
                            Repeater {
                                model: root.password.length
                                delegate: Item {
                                    id: charItem
                                    required property int index
                                    width: 20
                                    height: 20
                                    MaterialShape {
                                        id: shape
                                        anchors.centerIn: parent
                                        readonly property var charShapes: [
                                            MaterialShape.Shape.Clover4Leaf,
                                            MaterialShape.Shape.Arrow,
                                            MaterialShape.Shape.Pill,
                                            MaterialShape.Shape.SoftBurst,
                                            MaterialShape.Shape.Diamond,
                                            MaterialShape.Shape.ClamShell,
                                            MaterialShape.Shape.Pentagon
                                        ]
                                        shape: charShapes[charItem.index % charShapes.length]
                                        readonly property var charColors: [root.primary, root.secondary, root.tertiary]
                                        color: charColors[charItem.index % charColors.length]
                                        implicitSize: 0
                                        opacity: 0
                                        scale: 0.5
                                        Component.onCompleted: appear.start()
                                        ParallelAnimation {
                                            id: appear
                                            NumberAnimation { target: shape; property: "opacity"; to: 1; duration: 60 }
                                            NumberAnimation { target: shape; property: "scale"; to: 1; duration: 220; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.42, 1.67, 0.21, 0.90, 1, 1] }
                                            NumberAnimation { target: shape; property: "implicitSize"; to: 18; duration: 220; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.42, 1.67, 0.21, 0.90, 1, 1] }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    NkLabel { // placeholder ("Enter password" / "Incorrect password")
                        anchors.verticalCenter: parent.verticalCenter
                        x: 18
                        visible: root.password.length === 0
                        text: root.failed ? "Incorrect password" : "Enter password"
                        color: root.failed ? root.error : root.onSurfaceVariant
                        font.pixelSize: 15
                    }
                }
                NkRoundButton {
                    icon: root.busy ? "hourglass_top" : "arrow_right_alt"
                    highlighted: true
                    onClicked: root.login()
                }
            }

            // Right: sleep, power, restart
            NkPill {
                Item { implicitWidth: 2 }
                Row {
                    visible: view.batPct >= 0
                    Layout.leftMargin: 10
                    Layout.rightMargin: 6
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 4
                    NkIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        text: view.batCharging ? "bolt" : "battery_android_full"
                        font.variableAxes: ({ "FILL": 1 })
                        color: view.batPct <= 20 && !view.batCharging ? root.error : root.onSurfaceVariant
                    }
                    NkLabel {
                        anchors.verticalCenter: parent.verticalCenter
                        text: view.batPct
                        font.pixelSize: 15
                        color: view.batPct <= 20 && !view.batCharging ? root.error : root.onSurfaceVariant
                    }
                }
                NkRoundButton { icon: "dark_mode"; onClicked: Quickshell.execDetached(["systemctl", "suspend"]) }
                NkRoundButton { icon: "power_settings_new"; onClicked: Quickshell.execDetached(["systemctl", "poweroff"]) }
                NkRoundButton { icon: "restart_alt"; onClicked: Quickshell.execDetached(["systemctl", "reboot"]) }
                Item { implicitWidth: 2 }
            }
        }

        // Wrong password: shake the toolbars like ii does
        Connections {
            target: root
            function onShake() {
                shake.restart();
                field.forceActiveFocus();
            }
        }
        SequentialAnimation {
            id: shake
            NumberAnimation { target: toolbars; property: "anchors.horizontalCenterOffset"; to: -14; duration: 50 }
            NumberAnimation { target: toolbars; property: "anchors.horizontalCenterOffset"; to: 14; duration: 70 }
            NumberAnimation { target: toolbars; property: "anchors.horizontalCenterOffset"; to: -8; duration: 60 }
            NumberAnimation { target: toolbars; property: "anchors.horizontalCenterOffset"; to: 0; duration: 50 }
        }
    }
}
