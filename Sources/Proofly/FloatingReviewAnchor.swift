import AppKit
import ApplicationServices

@MainActor
enum FloatingReviewAnchor {
    static func frame(for snapshot: SelectedTextSnapshot, panelSize: NSSize, pointer: NSPoint = NSEvent.mouseLocation) -> NSRect {
        let screens = NSScreen.screens
        let pointerRect = NSRect(x: pointer.x, y: pointer.y, width: 1, height: 1)
        guard let primary = screens.first else { return NSRect(origin: pointer, size: panelSize) }

        let window: AXUIElement? = axAttribute(snapshot.element, kAXWindowAttribute as String)
            ?? axAttribute(snapshot.app, kAXFocusedWindowAttribute as String)
        let windowRect = window.flatMap(bounds).map { screenCoordinates($0, primaryTop: primary.frame.maxY) }
        let editorRect = bounds(of: snapshot.element).map { screenCoordinates($0, primaryTop: primary.frame.maxY) }
        let selectionRect = boundsOfSelection(snapshot).map { screenCoordinates($0, primaryTop: primary.frame.maxY) }

        func visiblePart(_ rect: NSRect?) -> NSRect? {
            guard var rect, rect.isUsable else { return nil }
            if let windowRect { rect = rect.intersection(windowRect) }
            return screens.contains(where: { $0.frame.intersects(rect) }) ? rect : nil
        }
        let fallback: NSRect
        if let region = visiblePart(editorRect) ?? visiblePart(windowRect) {
            fallback = region.contains(pointer) ? pointerRect : region
        } else {
            fallback = pointerRect
        }
        let target = visiblePart(selectionRect) ?? fallback
        let screen = screens.max { overlap($0.frame, target) < overlap($1.frame, target) } ?? primary
        return place(panelSize, beside: target.intersection(screen.frame), within: screen.visibleFrame)
    }

    static func screenCoordinates(_ rect: CGRect, primaryTop: CGFloat) -> NSRect {
        NSRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func place(_ requested: NSSize, beside rect: NSRect, within screen: NSRect) -> NSRect {
        let margin: CGFloat = 6
        let area = screen.insetBy(dx: margin, dy: margin)
        let width = min(requested.width, area.width)
        let height = min(requested.height, area.height)
        let above = rect.maxY + margin
        let below = rect.minY - margin - height
        let proposedY = above + height <= area.maxY || below < area.minY ? above : below
        return NSRect(x: min(max(rect.midX - width / 2, area.minX), area.maxX - width),
                      y: min(max(proposedY, area.minY), area.maxY - height),
                      width: width, height: height)
    }

    private static func overlap(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let rect = a.intersection(b)
        return rect.isNull ? 0 : rect.width * rect.height
    }

    private static func bounds(of element: AXUIElement) -> NSRect? {
        guard let position: AXValue = axAttribute(element, kAXPositionAttribute as String),
              let size: AXValue = axAttribute(element, kAXSizeAttribute as String),
              AXValueGetType(position) == .cgPoint, AXValueGetType(size) == .cgSize else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point),
              AXValueGetValue(size, .cgSize, &dimensions) else { return nil }
        let rect = NSRect(origin: point, size: dimensions)
        return rect.isUsable ? rect : nil
    }

    private static func boundsOfSelection(_ snapshot: SelectedTextSnapshot) -> NSRect? {
        var range = snapshot.range
        if range.location >= 0 && range.length > 0 {
            for length in [range.length, 1] {
                range.length = length
                if let argument = AXValueCreate(.cfRange, &range),
                   let rect = parameterizedBounds(snapshot.element, kAXBoundsForRangeParameterizedAttribute as CFString, argument) {
                    return rect
                }
            }
        }
        var markers: CFTypeRef?
        guard AXUIElementCopyAttributeValue(snapshot.element, "AXSelectedTextMarkerRange" as CFString, &markers) == .success,
              let markers else { return nil }
        return parameterizedBounds(snapshot.element, "AXBoundsForTextMarkerRange" as CFString, markers)
    }

    private static func parameterizedBounds(_ element: AXUIElement, _ name: CFString, _ argument: CFTypeRef) -> NSRect? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name, argument, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        let value = result as! AXValue
        var rect = CGRect.zero
        guard AXValueGetType(value) == .cgRect, AXValueGetValue(value, .cgRect, &rect), rect.isUsable else { return nil }
        return rect
    }
}

private extension CGRect {
    var isUsable: Bool {
        !isNull && origin.x.isFinite && origin.y.isFinite &&
        width.isFinite && height.isFinite && width > 0 && height > 0
    }
}
