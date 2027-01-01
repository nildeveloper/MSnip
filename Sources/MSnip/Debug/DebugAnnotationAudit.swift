#if DEBUG
import AppKit
import Carbon
import MSnipCore

extension DebugSettingsPersistenceAudit {
    /// 离屏投递真实按键和拖选事件，核对两种倍率下遮罩层的像素以及最终复制的图片。
    static func auditCrosshair() -> [String] {
        guard let screen = NSScreen.main else { return ["Missing crosshair test screen"] }
        for scale in [1, 2] {
            let size = CGSize(width: 640, height: 360)
            guard let image = DebugSettingsSnapshot.sampleImage(width: Int(screen.frame.width) * scale, height: 360 * scale)
            else { return ["Missing crosshair fixture"] }
            let snapshot = ScreenSnapshot(screen: screen, displayID: 0, cgImage: image)
            let region = CGRect(x: 60, y: 40, width: 320, height: 180)
            let window = WindowSnapshotItem(windowID: 1, ownerPID: getpid(), ownerName: "Test",
                globalBounds: region.offsetBy(dx: screen.frame.minX, dy: 0), layer: 0)
            let view = OverlayView(snapshot: snapshot, regionDetector: RegionDetector(windows: [window], chrome: .empty,
                primaryScreenHeight: screen.frame.maxY, snapMode: .windowOnly), annotationSettings: AnnotationSettings(),
                colorCopyFormat: .hex, showShortcutTips: true, lastHistorySelection: nil, pinHint: "")
            view.setFrameSize(size)
            view.dimSnapView.view.frame = view.bounds
            view.magnifierVisibilityOverride = false
            view.syncGPUChromeLayers()
            defer { view.barcodeScanTask?.cancel(); view.stopOverlayVSync(); view.clearSessionCallbacks() }
            func press(_ key: Int = kVK_ANSI_Z, _ flags: NSEvent.ModifierFlags = .shift, repeatKey: Bool = false) {
                view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: 1, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: repeatKey, keyCode: UInt16(key))!)
            }
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
                let event = NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil),
                    modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                case .leftMouseUp: view.mouseUp(with: event)
                default: view.mouseMoved(with: event)
                }
            }
            func spansScreen(_ x: Int, _ y: Int) -> Bool {
                let w = 640 * scale, h = 360 * scale
                guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: ColorSpaces.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                // 单独渲染翻转视图的根层时，需要补上窗口宿主的坐标变换。
                ctx.translateBy(x: 0, y: CGFloat(h))
                ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
                view.dimSnapView.view.layer?.render(in: ctx)
                guard let frame = ctx.makeImage() else { return false }
                let pixels = PixelSampler(cgImage: frame)
                func blue(_ px: Int, _ py: Int) -> Bool {
                    let (r, _, b) = pixels.sampleRGB(px: px, py: py)
                    return b - r > 120
                }
                return blue(x, 0) && blue(x, h - 1) && blue(0, y) && blue(w - 1, y)
                    && !blue(x - 1, 0) && !blue(0, y - 1)
            }

            mouse(.mouseMoved, 91.75, 68.75)
            guard view.crosshair == nil else { return ["Crosshairs leaked across captures"] }
            view.shiftTapCandidate = true
            press()
            guard !view.shiftTapCandidate else { return ["Shift-ruler would also change the color format"] }
            press(repeatKey: true)
            press(kVK_ANSI_Z, [.command, .shift])
            press(kVK_ANSI_Z, [.control, .shift])
            guard view.hoveredAutoRect == region, spansScreen(scale == 1 ? 91 : 183, scale == 1 ? 68 : 137),
                  !snapshot.isSamplerReady,
                  !view.caliperActive, view.shortcutTipsView.rows.contains(where: { $0.key.contains("⇧Z") })
            else { return ["Crosshairs failed over a snapped window at \(scale)×"] }
            // 模拟另一屏已锁定选区，当前屏不能抢悬停焦点，但十字线仍须移动。
            view.onHoverFocusRequest = { _ in false }
            mouse(.mouseMoved, 84, 127)
            guard view.lastMousePoint == nil, spansScreen(84 * scale, 127 * scale)
            else { return ["Crosshairs lost on a secondary display"] }
            mouse(.mouseMoved, -1, 127)
            guard view.crosshair?.isVisible == false else { return ["Crosshairs visible outside display"] }
            view.onHoverFocusRequest = nil
            mouse(.leftMouseDown, 40, 60)
            mouse(.leftMouseDragged, 340, 210)
            guard spansScreen(340 * scale, 210 * scale) else { return ["Crosshairs disappeared while dragging"] }
            mouse(.leftMouseUp, 340, 210)
            mouse(.leftMouseDown, 340, 210)
            mouse(.leftMouseDragged, 360, 230)
            mouse(.leftMouseUp, 360, 230)
            mouse(.leftMouseDown, 90, 100)
            mouse(.leftMouseDragged, 100, 110)
            mouse(.leftMouseUp, 100, 110)
            guard view.selection == CGRect(x: 50, y: 70, width: 320, height: 170),
                  spansScreen(100 * scale, 110 * scale) else { return ["Crosshairs interfered with resize or move"] }
            var output: [CGImage] = []
            view.onFinishCopy = { img, _, _ in output.append(img) }
            view.exportAndFinish(mode: .copy)
            press()
            view.exportAndFinish(mode: .copy)
            guard view.crosshair == nil, !spansScreen(100 * scale, 110 * scale),
                  output.count == 2, let a = output[0].dataProvider?.data,
                  let b = output[1].dataProvider?.data, CFEqual(a, b) else { return ["Crosshairs changed the export"] }
            // 只模拟正在编辑，避免离屏测试激活应用或抢走输入焦点。
            view.textField = NSTextField(frame: .zero)
            press()
            guard view.crosshair == nil else { return ["Text input triggered crosshairs"] }
            view.textField = nil
            view.canvasKeyMap[.caliper] = "k"
            view.canvasKeyMap[.textCapsule] = "z"
            view.syncShortcutTipsView()
            press(kVK_ANSI_K)
            press(kVK_ANSI_K, [.option, .shift])
            guard view.crosshair != nil, view.shortcutTipsView.rows.contains(where: { $0.key.contains("⇧K") })
            else { return ["Remapped crosshair shortcut failed"] }
            press(kVK_ANSI_K, [])
            guard view.caliperActive, view.crosshair == nil else { return ["Ruler shortcut failed"] }
            press(kVK_ANSI_K)
            guard !view.caliperActive, view.crosshair != nil else { return ["Ruler still active with crosshairs"] }
            view.clearSessionCallbacks()
            guard view.crosshair == nil else { return ["Crosshairs retained after capture"] }
        }
        return []
    }

    /// 离屏核对未框选前按空格临时切换「仅窗口」吸附，以及有选区后空格仍用于移动选区。
    static func auditSpaceWindowSnap() -> [String] {
        guard let screen = NSScreen.main,
              let image = DebugSettingsSnapshot.sampleImage(width: Int(screen.frame.width), height: 360)
        else { return ["Missing space window-snap fixture"] }
        let snapshot = ScreenSnapshot(screen: screen, displayID: 0, cgImage: image)
        let region = CGRect(x: 60, y: 40, width: 320, height: 180)
        let window = WindowSnapshotItem(windowID: 2, ownerPID: getpid(), ownerName: "Test",
            globalBounds: region.offsetBy(dx: screen.frame.minX, dy: 0), layer: 0)
        func makeView(_ initial: AutoSnapMode) -> OverlayView {
            let v = OverlayView(snapshot: snapshot, regionDetector: RegionDetector(windows: [window], chrome: .empty,
                primaryScreenHeight: screen.frame.maxY, snapMode: initial), annotationSettings: AnnotationSettings(),
                colorCopyFormat: .hex, showShortcutTips: true, lastHistorySelection: nil, pinHint: "")
            v.setFrameSize(CGSize(width: 640, height: 360))
            v.magnifierVisibilityOverride = false
            return v
        }
        func space(_ v: OverlayView, flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) {
            v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 1, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                isARepeat: repeatKey, keyCode: UInt16(kVK_Space))!)
        }

        let ctrlView = makeView(.windowAndControls)
        defer { ctrlView.barcodeScanTask?.cancel(); ctrlView.stopOverlayVSync(); ctrlView.clearSessionCallbacks() }
        var synced: [AutoSnapMode] = []
        ctrlView.onAutoSnapModeChanged = { synced.append($0) }
        ctrlView.lastMousePoint = CGPoint(x: 120, y: 100)
        space(ctrlView)
        space(ctrlView, repeatKey: true)
        space(ctrlView, flags: .command)
        space(ctrlView, flags: .shift)
        guard ctrlView.autoSnapMode == .windowOnly, ctrlView.hoveredAutoRect == region,
              synced == [.windowOnly],
              ctrlView.shortcutTipsView.rows.contains(where: { $0.key.contains("Space") || $0.key.contains("空格") })
        else { return ["Space failed to toggle window-only snap"] }
        space(ctrlView)
        guard ctrlView.autoSnapMode == .windowAndControls, synced == [.windowOnly, .windowAndControls]
        else { return ["Second Space failed to restore window-and-controls snap"] }
        space(ctrlView)
        ctrlView.selection = region
        space(ctrlView)
        guard ctrlView.spacePressed, ctrlView.autoSnapMode == .windowOnly
        else { return ["Space with active selection must drag instead of toggling snap mode"] }

        let offView = makeView(.off)
        defer { offView.barcodeScanTask?.cancel(); offView.stopOverlayVSync(); offView.clearSessionCallbacks() }
        offView.lastMousePoint = CGPoint(x: 120, y: 100)
        space(offView)
        guard offView.autoSnapMode == .windowOnly, offView.hoveredAutoRect == region
        else { return ["Space from off mode failed to snap window"] }
        space(offView)
        guard offView.autoSnapMode == .off, offView.hoveredAutoRect == nil
        else { return ["Second Space from off mode failed to clear snap"] }
        return []
    }

    static func auditCaptureTool() -> [String] {
        guard let screen = NSScreen.main, let image = DebugSettingsSnapshot.sampleImage(width: 480, height: 340)
        else { return ["Missing capture tool fixture"] }
        let region = CGRect(x: 40, y: 40, width: 340, height: 200)
        let window = WindowSnapshotItem(windowID: 1, ownerPID: getpid(), ownerName: "Test",
            globalBounds: region.offsetBy(dx: screen.frame.minX, dy: 0), layer: 0)
        let detector = RegionDetector(windows: [window], chrome: .empty, primaryScreenHeight: screen.frame.maxY,
                                      snapMode: .windowOnly)
        let prefs = AnnotationSettings()
        prefs.select(.ellipse)
        let view = OverlayView(snapshot: ScreenSnapshot(screen: screen, displayID: 0, cgImage: image),
            regionDetector: detector, annotationSettings: prefs, colorCopyFormat: .hex,
            showShortcutTips: false, lastHistorySelection: region, pinHint: "")
        defer { view.barcodeScanTask?.cancel(); detector.cancelBackgroundWork() }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            let event = NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil),
                modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        func key(_ code: UInt16, command: Bool = false, up: Bool = false) {
            let event = NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: command ? .command : [],
                timestamp: 1, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code)!
            if up { view.keyUp(with: event) } else { view.keyDown(with: event) }
        }
        func drag(_ x: CGFloat, _ y: CGFloat, to endX: CGFloat, _ endY: CGFloat) {
            mouse(.leftMouseDown, x, y)
            mouse(.leftMouseDragged, endX, endY)
            mouse(.leftMouseUp, endX, endY)
        }
        func clickWindow() { mouse(.leftMouseDown, 90, 90); mouse(.leftMouseUp, 90, 90) }

        clickWindow()
        guard view.selection == region, view.activeTool == nil else { return ["New captures must start without a tool"] }
        view.clearSelectionFromSibling()
        view.captureTool = .fixed(.rect)
        drag(40, 40, to: 45, 110)
        guard view.selection == nil, view.activeTool == nil else { return ["Invalid drag activated a tool"] }
        mouse(.leftMouseDown, 40, 40)
        mouse(.leftMouseDragged, 380, 240)
        guard view.activeTool == nil else { return ["Tool activated before mouse up"] }
        mouse(.leftMouseUp, 380, 240)
        guard view.selection == region, view.activeTool == .rect, view.toolbar.activeTool == .rect,
              !view.subbar.isHidden, view.subbar.activeTool == .rect,
              prefs.value.lastTool == .ellipse, prefs.value.tools.shape == .ellipse
        else { return ["Capture default did not sync both bars or overwrote editor preferences"] }
        key(49) // 空格拖动仍可调框。
        drag(90, 90, to: 100, 100)
        key(49, up: true)
        guard view.selection == region.offsetBy(dx: 10, dy: 10), view.doc.isEmpty, view.activeTool == .rect
        else { return ["Space-drag drew an annotation"] }
        key(53)
        drag(390, 250, to: 400, 260)
        guard view.activeTool == nil, view.selection?.maxX == 400, prefs.value.lastTool == .ellipse
        else { return ["Resizing reactivated the dismissed tool"] }
        view.clearSelectionFromSibling()
        clickWindow()
        drag(90, 90, to: 210, 160)
        guard view.doc.objects.first?.sourceTool == .rect, prefs.value.lastTool == .rect,
              prefs.value.tools.shape == .rect else { return ["Snap did not allow drawing immediately"] }
        view.handleToolbarAction(.selectTool(.solidRedaction))
        view.clearSelectionFromSibling()
        view.captureTool = .lastUsed
        clickWindow()
        guard view.activeTool == .solidRedaction else { return ["Last used tool lost on a new selection"] }
        guard view.captureTool.resolved(lastTool: nil) == nil, view.captureTool.resolved(lastTool: .eraser) == nil
        else { return ["A blank canvas must not activate an unavailable tool"] }
        view.clearSelectionFromSibling()
        view.captureTool = .fixed(.rect)
        key(14) // E 恢复上次选区
        guard view.selection == region, view.activeTool == .rect else { return ["Restored area lost the fixed tool"] }
        view.clearSelectionFromSibling()
        key(0, command: true)
        guard view.selection == view.bounds, view.activeTool == .rect else { return ["Select all lost the fixed tool"] }
        view.clearSelectionFromSibling()
        key(0) // 框选前按 A 预选箭头。
        clickWindow()
        guard view.activeTool == .arrow, prefs.value.lastTool == .arrow
        else { return ["Capture default replaced an explicit tool"] }
        view.clearSelectionFromSibling()
        view.setRecordingMode(true, notifySiblings: false)
        clickWindow()
        guard view.activeTool == nil, view.subbar.isHidden else { return ["Recording activated a capture tool"] }
        view.clearSelectionFromSibling()
        view.setRecordingMode(false, notifySiblings: false)
        view.quickLaunchMode = .quickLongShot
        var started = false
        view.onStartLongShot = { _, rect, _ in started = rect == region }
        clickWindow()
        guard started, view.activeTool == nil else { return ["Capture tool interfered with quick launch"] }
        return []
    }

    static func auditPolylineInput() -> [String] {
        guard let image = DebugSettingsSnapshot.sampleImage(width: 480, height: 340), let screen = NSScreen.main
        else { return ["Missing polyline fixture"] }
        let prefs = AnnotationSettings()
        let overlay = OverlayView(snapshot: ScreenSnapshot(screen: screen, displayID: 0, cgImage: image),
                                  regionDetector: RegionDetector(windows: [], chrome: .empty, primaryScreenHeight: screen.frame.height),
                                  annotationSettings: prefs, colorCopyFormat: .hex, showShortcutTips: false,
                                  lastHistorySelection: nil, pinHint: "")
        overlay.selection = CGRect(x: 20, y: 20, width: 410, height: 250)
        var copied = false
        overlay.onFinishCopy = { _, _, _ in copied = true }
        overlay.handleToolbarAction(.selectTool(.arrow))
        overlay.handleToolbarAction(.togglePolyline)
        let a = CGPoint(x: 85, y: 85), b = CGPoint(x: 240, y: 85), c = CGPoint(x: 240, y: 200)
        func click(_ view: NSView, _ pt: CGPoint, _ count: Int = 1, zoom: CGFloat = 1) {
            let location = view.convert(CGPoint(x: pt.x * zoom, y: pt.y * zoom), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 1,
                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
                if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
        }
        func key(_ view: NSView, _ code: UInt16, command: Bool = false) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? .command : [],
                timestamp: 1, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code)!)
        }
        click(overlay, a)
        click(overlay, b)
        key(overlay, 6, command: true)
        guard overlay.polyline.lastVertex == a, overlay.draftAnnotation == nil, overlay.toolbar.canUndo
        else { return ["Undo while drawing must step back one vertex"] }
        key(overlay, 53)
        guard overlay.selection != nil, overlay.doc.isEmpty, !overlay.toolbar.canUndo, !overlay.polyline.isActive
        else { return ["Escape canceled the capture instead of the draft"] }
        click(overlay, a)
        click(overlay, b)
        overlay.processLiveHoverPoint(c)
        guard overlay.doc.isEmpty, overlay.draftAnnotation?.payload == .arrow(from: a, to: c, anchors: [b])
        else { return ["Pointer preview committed a partial polyline"] }
        click(overlay, c)
        click(overlay, c, 2)
        guard !copied, overlay.doc.objects.count == 1, overlay.doc.objects[0].payload == .arrow(from: a, to: c, anchors: [b]),
              overlay.doc.undo(), overlay.doc.isEmpty, overlay.doc.redo() else { return ["Double click must finish exactly one arrow"] }
        let pin = PinAnnotationCanvasView(baseSampler: PixelSampler(cgImage: image), baseSize: NSSize(width: 480, height: 340),
                                          imageScale: 1, settings: prefs)
        pin.zoomProvider = { 0.5 }
        _ = pin.handleEditorToolbarAction(.selectTool(.line), baseImage: image)
        click(pin, a, zoom: 0.5)
        click(pin, b, zoom: 0.5)
        click(pin, c, zoom: 0.5)
        click(pin, c, 2, zoom: 0.5)
        guard pin.doc.objects.count == 1, pin.doc.objects[0].payload == .line(from: a, to: c, anchors: [b])
        else { return ["Scaled editor lost polyline vertices"] }
        let d = CGPoint(x: 85, y: 275), e = CGPoint(x: 355, y: 275)
        click(pin, d, zoom: 0.5)
        click(pin, e, zoom: 0.5)
        click(pin, c, zoom: 0.5)
        key(pin, 51)
        pin.previewPolyline(at: a, shift: false)
        key(pin, 36)
        guard pin.doc.objects.count == 2, pin.doc.objects[1].payload == .line(from: d, to: e)
        else { return ["Return included the unconfirmed cursor position"] }

        // 开启折线后，从空白处直接拖到另一端仍应画普通单段线。
        let from = CGPoint(x: 320, y: 45), to = CGPoint(x: 395, y: 160)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let p = type == .leftMouseDown ? from : to
            let event = NSEvent.mouseEvent(with: type, location: overlay.convert(p, to: nil), modifierFlags: [], timestamp: 2,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { overlay.mouseDown(with: event) }
            else if type == .leftMouseDragged { overlay.mouseDragged(with: event) }
            else { overlay.mouseUp(with: event) }
        }
        guard !overlay.polyline.isActive, overlay.doc.objects.count == 2,
              overlay.doc.objects[1].payload == .arrow(from: from, to: to) else { return ["Drag no longer draws a single arrow"] }
        return []
    }

    static func auditAnnotationPreferences() -> [String] {
        let old = #"{"defaultColorIndex":2,"defaultLineWidth":4,"defaultTextCapsule":true,"defaultArrowStyle":2}"#
        guard var cfg = try? JSONDecoder().decode(AppConfig.self, from: Data(old.utf8)),
              cfg.annotations.style.color == RGBAColor.presets[2], cfg.annotations.style.lineWidth == 4,
              cfg.annotations.style.textCapsule, cfg.annotations.style.arrowStyle == .openV,
              let image = DebugSettingsSnapshot.sampleImage(width: 400, height: 320)
        else { return ["Missing legacy annotation preferences"] }
        let invalid = #"{"shapeTool":9,"brushTool":2,"redactionTool":4,"lastTool":99,"pickedColor":"invalid","defaultColorIndex":1}"#
        guard let sanitized = try? JSONDecoder().decode(AppConfig.self, from: Data(invalid.utf8)),
              sanitized.annotations.tools == AnnotationToolChoices(), sanitized.annotations.lastTool == nil,
              sanitized.annotations.style.color == RGBAColor.presets[1] else { return ["Invalid preferences changed unrelated tools"] }
        let prefs = AnnotationSettings(cfg.annotations)
        prefs.onChange = { cfg.annotations = $0 }
        let editor = ImageInlineEditorView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        editor.annotationSettings = prefs
        editor.enter(title: "Test", cgImage: image, scaleFactor: 1, mode: .preview(writesToCollage: false, hasRevert: false))
        defer { editor.dismissInline() }
        for action: ToolbarView.Action in [.selectTool(.ellipse), .selectShapeStyle(.filled), .selectTool(.line),
                                          .toggleDashed, .togglePolyline, .selectStroke(1), .selectTool(.gaussianBlur), .selectStroke(12),
                                          .selectTool(.text), .selectStroke(8), .selectColor(RGBAColor(19, 65, 112))] {
            editor.handleToolbarAction(action)
        }
        editor.loadBaseImage(image)
        guard let canvas = editor.annotationCanvas, canvas.activeTool == .text,
              canvas.style.fontSize == 34, canvas.style.mosaicBlockSize == 26, canvas.style.lineWidth == 1,
              canvas.style.color == RGBAColor(19, 65, 112), canvas.style.dashed, canvas.style.polyline, canvas.style.shapeStyle == .filled,
              let data = try? JSONEncoder().encode(cfg),
              let loaded = try? JSONDecoder().decode(AppConfig.self, from: data),
              loaded.annotations == cfg.annotations, loaded.annotations.tools.shape == .ellipse,
              loaded.annotations.tools.brush == .line, loaded.annotations.tools.redaction == .gaussianBlur
        else { return ["Rebuilding or reopening the editor lost annotation preferences"] }
        let saved = cfg.annotations
        canvas.doc.append(Annotation(payload: .rect(CGRect(x: 5, y: 5, width: 90, height: 70)), style: AnnotationStyle()))
        canvas.selectedIndex = 0
        guard cfg.annotations == saved else { return ["Selecting an annotation changed the defaults"] }
        editor.handleToolbarAction(.selectColor(RGBAColor.presets[3]))
        canvas.selectedIndex = nil
        var expected = saved
        expected.style.color = RGBAColor.presets[3]
        guard cfg.annotations == expected, canvas.style == expected.style else { return ["Editing a color overwrote other defaults"] }
        let textOrigin = CGPoint(x: 55, y: 70), leader = CGPoint(x: 19, y: 20)
        let text = Annotation(payload: .text(origin: textOrigin, content: "Old", measuredSize: CGSize(width: 50, height: 30), tail: leader),
                              style: AnnotationStyle(fontSize: 25))
        canvas.doc.append(text)
        editor.handleToolbarAction(.selectTool(.rect))
        canvas.startTextField(at: .zero, existing: 1)
        guard canvas.activeStyleTool == .text, canvas.selectedIndex == 1, canvas.style.fontSize == 25,
              editor.subbarView.activeTool == .text else { return ["Editing text did not restore text controls"] }
        editor.handleToolbarAction(.selectStroke(9))
        canvas.textField?.stringValue = "  New  "
        canvas.commitTextField()
        guard case .text(let p, let value, let measured, let tail) = canvas.doc.objects[1].payload,
              p == textOrigin, tail == leader, value == "New", canvas.doc.objects[1].id == text.id,
              measured == AnnotationRenderer.measureText("New", fontSize: 37, capsule: false),
              canvas.doc.undo(), canvas.doc.objects[1] == text else { return ["Editing text lost its anchor, size or undo"] }
        canvas.startTextField(at: .zero, existing: 1)
        canvas.textField?.stringValue = "  "
        canvas.commitTextField()
        guard canvas.selectedIndex == nil, canvas.doc.objects.count == 1,
              canvas.style == cfg.annotations.style, canvas.doc.undo(), canvas.doc.objects[1] == text
        else { return ["Deleting edited text did not restore defaults and undo"] }
        return auditTextLayout(image: image)
    }

    /// 在未显示的窗口中使用真实的系统输入控件。换行、贴底和缩放都不能改变提交后的断行。
    private static func auditTextLayout(image: CGImage) -> [String] {
        let area = CGRect(x: 0, y: 0, width: 180, height: 220)
        let window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        defer { window.contentView = nil }
        let sampler = PixelSampler(cgImage: image)
        for zoom: CGFloat in [0.5, 1, 2] {
            let canvas = PinAnnotationCanvasView(baseSampler: sampler, baseSize: area.size, imageScale: 1)
            canvas.zoomProvider = { zoom }
            window.contentView = canvas
            for capsule in [false, true] {
                canvas.style = AnnotationStyle(fontSize: 18, textCapsule: capsule)
                canvas.startTextField(at: CGPoint(x: 10, y: 210), existing: nil)
                guard let field = canvas.textField, let editor = field.currentEditor() as? NSTextView,
                      let manager = editor.layoutManager, let container = editor.textContainer
                else { return ["Missing system annotation text editor"] }
                for part in ["第一行", "\n", "第二行文字较多需要自动换行末尾"] {
                    editor.insertText(part, replacementRange: editor.selectedRange())
                    manager.ensureLayout(for: container)
                    guard abs(container.size.width - field.bounds.width) < 0.1,
                          manager.usedRect(for: container).height <= field.bounds.height + 0.1,
                          area.contains(canvas.editingOuterBox)
                    else { return ["Annotation editor clipped its last line at zoom \(zoom)"] }
                }
                let preview = canvas.editingOuterBox
                canvas.commitTextField()
                guard case .text(let point, let value, let size, _) = canvas.doc.objects.last?.payload,
                      value == "第一行\n第二行文字较多需要自动换行末尾",
                      CGRect(origin: point, size: size) == preview
                else { return ["Committing text moved its frame or changed line breaks"] }
            }
        }
        return []
    }

    /// 用独立历史目录和未启动的录屏会话核对状态栏，不打开菜单或启动采集。
    static func auditStatusMenu() -> [String] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = AppController(config: AppConfig())
        app.historyRing = CaptureHistoryRing(directoryURL: dir, maxCount: 0)
        func released() -> Bool {
            app.statusItem == nil && app.statusMenu == nil && app.statusBarMouseMonitor == nil
                && app.historyRootItem == nil && app.historySubmenu == nil && app.renderedHistoryMenuIDs.isEmpty
                && app.updateMenuItem == nil && app.updateSepItem == nil && app.axMenuItem == nil && app.permWarnSepItem == nil
        }
        app.config.showMenuBarIcon = false
        app.rebuildMenu()
        guard released() else { return ["Hidden launch created a status item"] }
        for _ in 0..<2 {
            app.config.showMenuBarIcon = true
            app.rebuildMenu()
            guard let item = app.statusItem, item.isVisible, let menu = item.menu, app.statusBarMouseMonitor != nil else {
                return ["Enabling the menu bar did not install the menu and monitor"]
            }
            app.isStatusMenuOpen = true
            app.trackingRootMenu = menu
            app.config.showMenuBarIcon = false
            app.rebuildMenu()
            guard item.menu === menu else { return ["Removed an open status menu"] }
            app.menuDidClose(menu)
            guard released(), item.menu == nil else { return ["Closing the hidden menu retained status resources"] }
        }
        let recording = RegionRecordingSession(recoveryDirectory: dir)
        app.activeRecording = recording
        app.updateMenuBarRecordingState(true)
        guard let item = app.statusItem, item.isVisible, item.button?.image?.isTemplate == false,
              item.menu?.items.contains(where: { $0.action == #selector(AppController.cancelActiveRecordingFromMenu) }) == true
        else { return ["Missing temporary recording controls"] }
        recording.trimController = RecordingTrimWindowController()
        app.updateMenuBarRecordingState(false)
        guard app.statusItem === item, item.button?.image?.isTemplate == true,
              item.menu?.items.first?.action == #selector(AppController.finishActiveRecordingFromMenu)
        else { return ["Missing recording editor shortcut"] }
        app.activeRecording = nil
        app.updateMenuBarRecordingState(false)
        return released() ? [] : ["Recording retained the temporary status item"]
    }

    static func auditToolbarSymbols() -> [String] {
        for action in [CanvasAction.text, .longShot, .ocr, .translate] {
            let symbol = action.symbol
            guard MSnipUITheme.menuSymbol(symbol)?.isTemplate == true else { return ["Missing menu icon: \(symbol)"] }
        }
        // 走真实的菜单构建路径。状态项不挂到系统菜单栏，历史目录也与用户隔离。
        let history = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: history) }
        let owner = AppController(config: AppConfig())
        owner.historyRing = CaptureHistoryRing(directoryURL: history)
        owner.statusItem = NSStatusItem()
        owner.rebuildMenu()
        guard let menu = owner.statusItem?.menu, !menu.items.isEmpty else { return ["Missing status menu"] }

        // 从真实工具栏收集符号，连同记住的同组工具、撤销组和录屏准备栏一起检查。
        let bar = ToolbarView()
        bar.canUndo = true
        bar.showsShelfButton = true
        var symbols = Set<String>()
        func collect() {
            bar.rebuildItems()
            for item in bar.items {
                switch item.visual {
                case .icon(let symbol, _, _, _), .groupedTool(let symbol, _, _): symbols.insert(symbol)
                default: break
                }
            }
        }
        collect()
        let tools = bar.items.compactMap { item -> CGFloat? in
            guard case .groupedTool = item.visual else { return nil }
            return item.rect.midX
        }
        guard tools.count == 7, zip(tools, tools.dropFirst()).allSatisfy({ (34...36).contains($1 - $0) }) else {
            return ["Uneven capture tool spacing"]
        }
        for tool in [ToolKind.ellipse, .spotlight, .highlighter, .line, .gaussianBlur, .solidRedaction] {
            bar.activeTool = tool
            collect()
        }
        bar.isRecordingMode = true
        collect()
        bar.recordingSetup = .init(format: .mp4, microphone: true)
        collect()
        // 通过实际绘制入口检查矢量路径和系统字形，不用字号或画板尺寸代替可见墨迹。
        for scale in 1...3 {
            let pixels = 24 * scale
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32), let data = rep.bitmapData else {
                return ["Missing toolbar test bitmap"]
            }
            rep.size = NSSize(width: 24, height: 24)
            guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return ["Missing toolbar test context"] }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            let bounds = CGRect(origin: .zero, size: rep.size)
            func checkInk(_ label: String, menuIcon: Bool) -> String? {
                var minX = pixels, minY = pixels, maxX = -1, maxY = -1
                var coverage = 0
                for y in 0..<pixels {
                    for x in 0..<pixels {
                        let a = Int(data[y * rep.bytesPerRow + x * 4 + 3])
                        coverage += a
                        guard a >= 75 else { continue }
                        minX = min(minX, x); minY = min(minY, y)
                        maxX = max(maxX, x); maxY = max(maxY, y)
                    }
                }
                let height = maxY - minY + 1
                let side = max(maxX - minX + 1, height)
                let ink = coverage / (255 * scale * scale)
                guard (12 * scale...18 * scale).contains(side), (20...105).contains(ink),
                      !menuIcon || (11 * scale...15 * scale).contains(height),
                      abs(minX + maxX + 1 - pixels) <= 2 * scale,
                      abs(minY + maxY + 1 - pixels) <= 2 * scale else {
                    return "\(label) at \(scale)x: \(maxX - minX + 1)×\(height)px, coverage \(ink)"
                }
                return nil
            }
            for symbol in symbols {
                context.cgContext.clear(bounds)
                ToolbarView.drawToolbarIcon(symbol, in: bounds, alpha: 1, tint: .black)
                if let error = checkInk("Toolbar icon \(symbol)", menuIcon: false) { return [error] }
            }
            for item in menu.items where !item.isSeparatorItem {
                guard let image = item.image, image.isTemplate else { return ["Missing menu template: \(item.title)"] }
                context.cgContext.clear(bounds)
                let x = GeekTheme.snap(bounds.midX - image.size.width / 2, scale: CGFloat(scale))
                let y = GeekTheme.snap(bounds.midY - image.size.height / 2, scale: CGFloat(scale))
                image.draw(in: CGRect(origin: CGPoint(x: x, y: y), size: image.size))
                if let error = checkInk("Status menu icon \(item.title)", menuIcon: true) { return [error] }
            }
        }
        return []
    }
}

@MainActor
extension DebugSettingsSnapshot {
    static func auditSolidRedaction(to dir: URL, suffix: String) -> [String] {
        guard let screen = NSScreen.main, let image = sampleImage(width: 600, height: 400),
              var config = try? JSONDecoder().decode(AppConfig.self, from: Data(#"{"defaultColorIndex":3}"#.utf8)),
              config.annotations.style.redactionColor == RGBAColor(0, 0, 0) else { return ["Missing default redaction color"] }
        let prefs = AnnotationSettings(config.annotations)
        prefs.onChange = { config.annotations = $0 }
        let overlay = OverlayView(snapshot: ScreenSnapshot(screen: screen, displayID: 0, cgImage: image),
            regionDetector: RegionDetector(windows: [], chrome: .empty, primaryScreenHeight: screen.frame.height),
            annotationSettings: prefs, colorCopyFormat: .hex, showShortcutTips: false, lastHistorySelection: nil, pinHint: "")
        overlay.selection = CGRect(x: 20, y: 20, width: 420, height: 260)
        overlay.handleToolbarAction(.selectTool(.mosaic))
        let sub = overlay.subbar
        func press(_ label: String) -> Bool {
            sub.subviews.first { !$0.isHidden && $0.accessibilityLabel() == label }?.accessibilityPerformPress() == true
        }
        guard press(ToolKind.solidRedaction.title), overlay.activeTool == .solidRedaction,
              press(L("纯白")), overlay.style.redactionColor == RGBAColor(255, 255, 255),
              press(L("纯黑")), overlay.style.redactionColor == RGBAColor(0, 0, 0)
        else { return ["Redaction modes or quick colors are unreachable"] }
        let start = CGPoint(x: 84, y: 92), end = CGPoint(x: 220, y: 154)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let p = overlay.convert(type == .leftMouseDown ? start : end, to: nil)
            let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 1,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { overlay.mouseDown(with: event) }
            else if type == .leftMouseDragged { overlay.mouseDragged(with: event) }
            else { overlay.mouseUp(with: event) }
        }
        guard overlay.doc.objects.count == 1, overlay.selectedObjectIndex == 0,
              overlay.doc.objects[0].sourceTool == .solidRedaction,
              press(L("自定义遮挡颜色")), let picker = sub.redactionControls?.picker,
              let root = picker.debugContentView,
              let field = root.subviews.flatMap({ $0.subviews }).compactMap({ $0 as? NSTextField }).first,
              let done = root.subviews.compactMap({ $0 as? GeekButton }).first else { return ["Missing solid color picker"] }
        let custom = RGBAColor(19, 91, 166)
        for value in ["#123", custom.formatted(as: .hex)] {
            field.stringValue = value
            picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        writePNG(root, named: "\(suffix)-pop-redaction", to: dir, background: GeekTheme.cardBg)
        let initial = config.annotations
        guard initial.style.redactionColor == RGBAColor(0, 0, 0), done.accessibilityPerformPress(),
              overlay.doc.objects[0].style.redactionColor == custom, overlay.style.color == RGBAColor.presets[3],
              overlay.doc.undo(), overlay.doc.objects.first?.style.redactionColor == RGBAColor(0, 0, 0), overlay.doc.redo()
        else { return ["Picking a solid color must be one undoable edit, independent of the drawing color"] }
        writePNG(sub, named: "\(suffix)-bar-redaction-custom", to: dir, background: .gray)
        overlay.handleToolbarAction(.selectStroke(17))
        guard config.annotations.style.lineWidth == initial.style.lineWidth,
              config.annotations.style.mosaicBlockSize == initial.style.mosaicBlockSize,
              let data = try? JSONEncoder().encode(config), let restored = try? JSONDecoder().decode(AppConfig.self, from: data),
              restored.annotations.tools.redaction == .solidRedaction, restored.annotations.style.redactionColor == custom
        else { return ["Redaction changed a size or lost its color on reload"] }
        var outputs: [CGImage] = []
        overlay.onFinishCopy = { image, _, _ in outputs.append(image) }
        overlay.onFinishSave = { image, _, _ in outputs.append(image) }
        overlay.exportAndFinish(mode: .copy)
        overlay.exportAndFinish(mode: .save)
        guard outputs.count == 2, outputs.allSatisfy({ image in
            let sampler = PixelSampler(cgImage: image)
            return sampler.sampleRGB(px: image.width / 3, py: image.height / 3) == (19, 91, 166)
        }) else { return ["Save and copy must both receive a flattened redaction"] }
        let shared = AnnotationSettings(restored.annotations)
        let canvas = PinAnnotationCanvasView(baseSampler: PixelSampler(cgImage: image), baseSize: CGSize(width: 600, height: 400),
                                             imageScale: 1, settings: shared)
        let mask = canvas.buildDraft(tool: .solidRedaction, from: start, to: end, shift: false)
        guard canvas.activeTool == .solidRedaction, mask.style.redactionColor == custom else { return ["Pin lost the last mode"] }
        let editor = ImageInlineEditorView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        editor.annotationSettings = shared
        editor.enter(title: "Test", cgImage: image, scaleFactor: 1, mode: .preview(writesToCollage: false, hasRevert: false))
        defer { editor.dismissInline() }
        editor.annotationCanvas?.doc.append(mask)
        editor.annotationCanvas?.selectedIndex = 0
        editor.handleToolbarAction(.selectColor(RGBAColor(255, 255, 255)))
        guard let baked = editor.bakeCurrentImage(),
              PixelSampler(cgImage: baked).sampleRGB(px: 160, py: 120) == (255, 255, 255),
              shared.value.style.color == RGBAColor.presets[3] else { return ["Inline editor failed to recolor redaction"] }
        return GeekAccessibility.audit(in: root)
    }
}
#endif
