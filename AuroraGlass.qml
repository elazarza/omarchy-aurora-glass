pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Aurora Glass: a slab of frosted ice behind the bar with the northern lights drifting inside it,
// drawn in the current theme's own greens, cyans, blues and magentas.
//
// The widget itself takes no room on the bar. It draws the glass in a window of its own on the
// bottom layer, along the bar's edge, so the bar keeps all its widgets and only needs its
// background set to clear (or glassy, which blurs the aurora as well).
//
// Every layer is painted once, and again only when the size or the theme changes. The veils are
// painted twice as long as the bar with a pattern that repeats after one length, and the drift
// only slides them along on the GPU, so nothing repaints while they move.
//
// Settings, inline on the widget's entry in shell.json (`omarchy bar set elazarza.aurora-glass ...`):
//   motion    "hover" (default): the aurora drifts while the pointer is on the bar, and stands
//             still, costing nothing, the rest of the time. "always", or "still".
//   strength  0..1, how strongly the aurora shows behind the bar's text. Default 0.7.
BarWidget {
  id: root
  moduleName: "elazarza.aurora-glass"

  implicitWidth: 0
  implicitHeight: 0

  readonly property string motion: {
    let m = settings && settings.motion ? String(settings.motion) : "hover"
    return m === "always" || m === "still" ? m : "hover"
  }
  readonly property real strength: {
    let s = settings && settings.strength !== undefined ? Number(settings.strength) : 0.7
    return isNaN(s) ? 0.7 : Math.max(0, Math.min(1, s))
  }

  readonly property var barWindow: root.QsWindow ? root.QsWindow.window : null
  readonly property var barScreen: barWindow ? barWindow.screen : null
  readonly property string position: bar ? bar.position : "top"
  readonly property bool barHidden: bar ? bar.barHidden : false

  // The pointer on the bar. A passive handler on the bar window's content sees it without taking
  // any event from the widgets.
  property var hoverHandler: null
  readonly property bool hovered: !!hoverHandler && hoverHandler.hovered
  Component {
    id: hoverComponent
    HoverHandler {}
  }
  function attachHover() {
    if (hoverHandler || !root.QsWindow || !root.QsWindow.contentItem) return
    hoverHandler = hoverComponent.createObject(root.QsWindow.contentItem)
  }
  Component.onCompleted: attachHover()
  onBarWindowChanged: attachHover()
  Component.onDestruction: if (hoverHandler) hoverHandler.destroy()

  // The theme's palette, read from its colors.toml (the shell only exposes a few roles of it).
  property var themeColors: ({})
  FileView {
    id: colorsFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.themeColors = root.parseColors(text())
  }
  Connections {
    target: Commons.Color
    function onAccentChanged() { colorsFile.reload() }
  }
  function parseColors(toml) {
    let out = {}
    let lines = String(toml || "").split("\n")
    for (let i = 0; i < lines.length; ++i) {
      let m = lines[i].match(/^\s*([a-z_]+)\s*=\s*"(#[0-9a-fA-F]{6})(?:[0-9a-fA-F]{2})?"/)
      if (m) out[m[1]] = m[2]
    }
    return out
  }
  function pick(names, fallback) {
    for (let i = 0; i < names.length; ++i)
      if (themeColors[names[i]]) return themeColors[names[i]]
    return fallback
  }
  function shade(c, k) {
    let q = Qt.color(c)
    return Qt.rgba(q.r * k, q.g * k, q.b * k, 1)
  }
  readonly property var material: {
    let bg = Commons.Color.background
    let accent = Commons.Color.accent
    return {
      body: [pick(["lighter_background"], shade(bg, 1.5)), pick(["background"], bg), pick(["darker_background"], shade(bg, 0.6))],
      bodyAlpha: 0.8,
      aurora: [pick(["green"], accent), pick(["cyan"], accent), pick(["blue"], accent), pick(["magenta"], accent)],
      frost: pick(["light_foreground", "bright_foreground", "foreground"], Commons.Color.foreground),
      rim: pick(["bright_cyan", "cyan"], accent)
    }
  }

  PanelWindow {
    id: glassWindow

    readonly property bool vertical: root.position === "left" || root.position === "right"
    readonly property int thickness: root.barSize

    screen: root.barScreen
    visible: !!root.barScreen && !root.barHidden && thickness > 0
    color: "transparent"
    surfaceFormat.opaque: false
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "aurora-glass"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    anchors {
      top: root.position === "top" || glassWindow.vertical
      bottom: root.position === "bottom" || glassWindow.vertical
      left: root.position === "left" || !glassWindow.vertical
      right: root.position === "right" || !glassWindow.vertical
    }
    implicitWidth: vertical ? thickness : 0
    implicitHeight: vertical ? 0 : thickness

    // The glass is drawn lying along a top bar, with its aurora hem on the edge that faces the
    // screen: turned a quarter for a side bar, and half way round for a bottom one.
    Item {
      anchors.centerIn: parent
      width: glassWindow.vertical ? parent.height : parent.width
      height: glassWindow.vertical ? parent.width : parent.height
      rotation: root.position === "left" ? -90 : root.position === "right" ? 90 : root.position === "bottom" ? 180 : 0

      Glass {
        anchors.fill: parent
        material: root.material
        strength: root.strength
        flowing: root.motion !== "still" && !Style.reduceMotion && glassWindow.visible
        paused: root.motion === "hover" && !root.hovered
      }
    }
  }

  component Glass: Item {
    id: glass

    property var material
    property real strength: 1
    property bool flowing: true
    property bool paused: false
    // Seconds for the near veil to drift one bar length; the far one takes 1.7 times as long.
    property real flowSeconds: 30

    property real drift: 0
    property real driftFar: 0

    function repaint() {
      base.requestPaint()
      near.requestPaint()
      far.requestPaint()
      front.requestPaint()
    }

    // Painted at a rested size; a resize stretches the last paint until the size settles.
    property real paintWidth: 0
    property real paintHeight: 0
    function resized() {
      if (paintWidth <= 0 || paintHeight <= 0) {
        paintWidth = width
        paintHeight = height
        repaint()
      } else {
        settle.restart()
      }
    }
    Timer {
      id: settle
      interval: 160
      onTriggered: {
        glass.paintWidth = glass.width
        glass.paintHeight = glass.height
        glass.repaint()
      }
    }
    onWidthChanged: resized()
    onHeightChanged: resized()
    onMaterialChanged: repaint()

    NumberAnimation on drift {
      from: 0
      to: 1
      duration: glass.flowSeconds * 1000
      loops: Animation.Infinite
      running: glass.flowing
      paused: glass.flowing && glass.paused
    }
    NumberAnimation on driftFar {
      from: 0
      to: 1
      duration: glass.flowSeconds * 1700
      loops: Animation.Infinite
      running: glass.flowing
      paused: glass.flowing && glass.paused
    }

    function rgba(c, a) {
      let q = Qt.color(c)
      return "rgba(" + Math.round(q.r * 255) + "," + Math.round(q.g * 255) + "," + Math.round(q.b * 255) + "," + Math.max(0, Math.min(1, q.a * a)).toFixed(3) + ")"
    }
    function rnd(i, k) {
      let s = Math.sin(i * 127.1 + k * 311.7) * 43758.5453
      return s - Math.floor(s)
    }
    function mix(a, b, t) {
      let p = Qt.color(a), q = Qt.color(b)
      return Qt.rgba(p.r + (q.r - p.r) * t, p.g + (q.g - p.g) * t, p.b + (q.b - p.b) * t, 1)
    }

    // A veil of aurora over two lengths, with a pattern that repeats after one (every wave has a
    // whole number of periods per length), so sliding it by a length loops without a seam. `rays`:
    // the near veil's fine vertical rays and bright hem; the far one is a soft glow.
    function paintVeil(ctx, w, h, colors, seed, rays) {
      ctx.reset()
      if (w < 2 || h < 2) return
      let TAU = Math.PI * 2
      let ph = function (k) { return glass.rnd(seed, k) * TAU }
      let step = 2
      for (let x = 0; x < 2 * w; x += step) {
        let u = x / w
        let hem = h * (rays ? 0.62 : 0.5) + h * 0.16 * Math.sin(TAU * u + ph(1)) + h * 0.07 * Math.sin(TAU * 3 * u + ph(2))
        let burn = 0.56 + 0.34 * Math.sin(TAU * 2 * u + ph(3)) + 0.22 * Math.sin(TAU * 5 * u + ph(4))
        burn = Math.max(0, Math.min(1, burn))
        burn = burn * burn * (3 - 2 * burn)
        if (rays) burn *= 0.45 + 0.55 * Math.abs(Math.sin(TAU * 41 * u + ph(5)) * Math.sin(TAU * 17 * u + ph(6)))
        if (burn < 0.02) continue
        let hue = 0.5 + 0.5 * Math.sin(TAU * u + ph(7))
        let low = glass.mix(colors[0], colors[1 % colors.length], hue)
        let high = colors[2 % colors.length]
        let g = ctx.createLinearGradient(0, 0, 0, h)
        let at = Math.max(0.05, Math.min(0.95, hem / h))
        g.addColorStop(0, glass.rgba(high, (rays ? 0.2 : 0.3) * burn))
        g.addColorStop(Math.max(0, at - 0.42), glass.rgba(glass.mix(high, low, 0.5), (rays ? 0.5 : 0.42) * burn))
        g.addColorStop(at, glass.rgba(low, (rays ? 1.0 : 0.55) * burn))
        g.addColorStop(Math.min(1, at + (rays ? 0.07 : 0.2)), glass.rgba(low, 0))
        g.addColorStop(1, glass.rgba(low, 0))
        ctx.fillStyle = g
        ctx.fillRect(x, 0, step + 0.5, h)
      }
    }

    // The ice: the night body, a faint glow where the aurora light pools, and stars.
    Canvas {
      id: base
      anchors.fill: parent
      canvasSize: Qt.size(Math.max(1, glass.paintWidth), Math.max(1, glass.paintHeight))
      onPaint: {
        let ctx = base.getContext("2d")
        let m = glass.material
        let w = glass.paintWidth, h = glass.paintHeight
        ctx.reset()
        if (!m || w < 2 || h < 2) return
        let body = ctx.createLinearGradient(0, 0, 0, h)
        for (let i = 0; i < m.body.length; ++i)
          body.addColorStop(m.body.length === 1 ? 0 : i / (m.body.length - 1), glass.rgba(m.body[i], m.bodyAlpha))
        ctx.fillStyle = body
        ctx.fillRect(0, 0, w, h)
        let pool = ctx.createLinearGradient(0, h * 0.55, 0, h)
        pool.addColorStop(0, glass.rgba(m.aurora[0], 0))
        pool.addColorStop(1, glass.rgba(m.aurora[0], 0.16))
        ctx.fillStyle = pool
        ctx.fillRect(0, h * 0.55, w, h * 0.45)
        let count = Math.round(w / 14)
        for (let s = 0; s < count; ++s) {
          let sx = glass.rnd(s, 11) * w, sy = glass.rnd(s, 12) * h * 0.8
          let b = glass.rnd(s, 13)
          if (b > 0.97) {
            let halo = ctx.createRadialGradient(sx, sy, 0, sx, sy, 2.2)
            halo.addColorStop(0, glass.rgba(m.frost, 0.85))
            halo.addColorStop(1, glass.rgba(m.frost, 0))
            ctx.fillStyle = halo
            ctx.fillRect(sx - 2.5, sy - 2.5, 5, 5)
          } else {
            ctx.fillStyle = glass.rgba(m.frost, 0.12 + 0.35 * b)
            ctx.fillRect(sx, sy, 0.8, 0.8)
          }
        }
      }
    }

    // The two veils, drifting in opposite directions.
    Item {
      id: veils
      anchors.fill: parent
      visible: false
      layer.enabled: true
      Canvas {
        id: far
        width: glass.width * 2
        height: glass.height
        x: -glass.width + glass.driftFar * glass.width
        canvasSize: Qt.size(Math.max(1, glass.paintWidth * 2), Math.max(1, glass.paintHeight))
        onPaint: {
          let a = glass.material ? glass.material.aurora : []
          if (a.length) glass.paintVeil(far.getContext("2d"), glass.paintWidth, glass.paintHeight, [a[2 % a.length], a[3 % a.length], a[2 % a.length]], 7, false)
        }
      }
      Canvas {
        id: near
        width: glass.width * 2
        height: glass.height
        x: -glass.drift * glass.width
        canvasSize: Qt.size(Math.max(1, glass.paintWidth * 2), Math.max(1, glass.paintHeight))
        onPaint: {
          if (glass.material) glass.paintVeil(near.getContext("2d"), glass.paintWidth, glass.paintHeight, glass.material.aurora, 3, true)
        }
      }
    }

    MultiEffect {
      anchors.fill: parent
      source: veils
      // No padding: the aurora stays inside the glass rather than glowing past its edges.
      autoPaddingEnabled: false
      blurEnabled: true
      blur: 0.08
      blurMax: 6
      brightness: 0.12
      saturation: 0.3
      opacity: glass.strength
    }

    // In front: frost on the outer edge and a hem of aurora light on the edge facing the screen.
    Canvas {
      id: front
      anchors.fill: parent
      canvasSize: Qt.size(Math.max(1, glass.paintWidth), Math.max(1, glass.paintHeight))
      onPaint: {
        let ctx = front.getContext("2d")
        let m = glass.material
        let w = glass.paintWidth, h = glass.paintHeight
        ctx.reset()
        if (!m || w < 2 || h < 2) return
        let sheen = ctx.createLinearGradient(0, 0, 0, h * 0.5)
        sheen.addColorStop(0, glass.rgba(m.frost, 0.22))
        sheen.addColorStop(0.35, glass.rgba(m.frost, 0.05))
        sheen.addColorStop(1, glass.rgba(m.frost, 0))
        ctx.fillStyle = sheen
        ctx.fillRect(0, 0, w, h * 0.5)
        let hem = ctx.createLinearGradient(0, 0, w, 0)
        let n = m.aurora.length
        hem.addColorStop(0, glass.rgba(m.aurora[0], 0))
        for (let i = 0; i < n; ++i)
          hem.addColorStop(0.1 + 0.8 * (n === 1 ? 0.5 : i / (n - 1)), glass.rgba(m.aurora[i], 0.75))
        hem.addColorStop(1, glass.rgba(m.aurora[n - 1], 0))
        ctx.strokeStyle = hem
        ctx.lineWidth = 1.2
        ctx.beginPath()
        ctx.moveTo(0, h - 0.6)
        ctx.lineTo(w, h - 0.6)
        ctx.stroke()
      }
    }
  }
}
