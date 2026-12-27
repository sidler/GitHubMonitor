// point.swift <x> <y> [command]
//
// Moves the pointer there, in points from the top left of the screen, and
// clicks with Command held if asked to. System Events can click, but not
// with a key held, and not on a line of code: a diff's rows are text.
import CoreGraphics
import Foundation
let a = CommandLine.arguments
guard a.count >= 3, let x = Double(a[1]), let y = Double(a[2]) else { exit(1) }
let place = CGPoint(x: x, y: y)
func post(_ type: CGEventType, at point: CGPoint, _ flags: CGEventFlags = []) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
    event?.flags = flags
    event?.post(tap: .cghidEventTap)
    usleep(150_000)
}
// Twice: the row under the pointer learns of it from a movement over it.
post(.mouseMoved, at: CGPoint(x: x - 6, y: y))
post(.mouseMoved, at: place)
usleep(300_000)
if a.count > 3 {
    post(.leftMouseDown, at: place, .maskCommand)
    post(.leftMouseUp, at: place, .maskCommand)
}
