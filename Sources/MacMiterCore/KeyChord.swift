import Foundation

/// Modifier keys MacMiter cares about. Independent of Carbon/AppKit so core logic stays testable.
public struct ModifierSet: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let command = ModifierSet(rawValue: 1 << 0)
    public static let option = ModifierSet(rawValue: 1 << 1)
    public static let control = ModifierSet(rawValue: 1 << 2)
    public static let shift = ModifierSet(rawValue: 1 << 3)
}

/// Virtual key codes (ANSI layout, `kVK_*` values from HIToolbox). Hard-coded so core has no Carbon dependency.
public enum KeyCode {
    public static let a: UInt32 = 0
    public static let s: UInt32 = 1
    public static let d: UInt32 = 2
    public static let f: UInt32 = 3
    public static let h: UInt32 = 4
    public static let g: UInt32 = 5
    public static let z: UInt32 = 6
    public static let x: UInt32 = 7
    public static let c: UInt32 = 8
    public static let v: UInt32 = 9
    public static let b: UInt32 = 11
    public static let q: UInt32 = 12
    public static let w: UInt32 = 13
    public static let e: UInt32 = 14
    public static let r: UInt32 = 15
    public static let y: UInt32 = 16
    public static let t: UInt32 = 17
    public static let one: UInt32 = 18
    public static let two: UInt32 = 19
    public static let three: UInt32 = 20
    public static let four: UInt32 = 21
    public static let six: UInt32 = 22
    public static let five: UInt32 = 23
    public static let equal: UInt32 = 24
    public static let nine: UInt32 = 25
    public static let seven: UInt32 = 26
    public static let minus: UInt32 = 27
    public static let eight: UInt32 = 28
    public static let zero: UInt32 = 29
    public static let rightBracket: UInt32 = 30
    public static let o: UInt32 = 31
    public static let u: UInt32 = 32
    public static let leftBracket: UInt32 = 33
    public static let i: UInt32 = 34
    public static let p: UInt32 = 35
    public static let returnKey: UInt32 = 36
    public static let l: UInt32 = 37
    public static let j: UInt32 = 38
    public static let quote: UInt32 = 39
    public static let k: UInt32 = 40
    public static let semicolon: UInt32 = 41
    public static let backslash: UInt32 = 42
    public static let comma: UInt32 = 43
    public static let slash: UInt32 = 44
    public static let n: UInt32 = 45
    public static let m: UInt32 = 46
    public static let period: UInt32 = 47
    public static let tab: UInt32 = 48
    public static let space: UInt32 = 49
    public static let grave: UInt32 = 50
    public static let delete: UInt32 = 51
    public static let escape: UInt32 = 53
    public static let f1: UInt32 = 122
    public static let f2: UInt32 = 120
    public static let f3: UInt32 = 99
    public static let f4: UInt32 = 118
    public static let f5: UInt32 = 96
    public static let f6: UInt32 = 97
    public static let f7: UInt32 = 98
    public static let f8: UInt32 = 100
    public static let f9: UInt32 = 101
    public static let f10: UInt32 = 109
    public static let f11: UInt32 = 103
    public static let f12: UInt32 = 111
    public static let f18: UInt32 = 79
    public static let f19: UInt32 = 80
    public static let leftArrow: UInt32 = 123
    public static let rightArrow: UInt32 = 124
    public static let downArrow: UInt32 = 125
    public static let upArrow: UInt32 = 126
}

/// A key plus modifiers, e.g. ⌃⌥←.
public struct KeyChord: Hashable, Sendable, Codable {
    public var keyCode: UInt32
    public var modifiers: ModifierSet

    public init(keyCode: UInt32, modifiers: ModifierSet) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Symbols in the standard macOS order ⌃⌥⇧⌘ followed by the key.
    public var displayString: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + Self.keyName(keyCode)
    }

    public static func keyName(_ code: UInt32) -> String {
        switch code {
        case KeyCode.tab: "⇥"
        case KeyCode.returnKey: "↩"
        case KeyCode.space: "Space"
        case KeyCode.delete: "⌫"
        case KeyCode.escape: "⎋"
        case KeyCode.leftArrow: "←"
        case KeyCode.rightArrow: "→"
        case KeyCode.upArrow: "↑"
        case KeyCode.downArrow: "↓"
        case KeyCode.a: "A"
        case KeyCode.b: "B"
        case KeyCode.c: "C"
        case KeyCode.d: "D"
        case KeyCode.e: "E"
        case KeyCode.f: "F"
        case KeyCode.g: "G"
        case KeyCode.h: "H"
        case KeyCode.i: "I"
        case KeyCode.j: "J"
        case KeyCode.k: "K"
        case KeyCode.l: "L"
        case KeyCode.m: "M"
        case KeyCode.n: "N"
        case KeyCode.o: "O"
        case KeyCode.p: "P"
        case KeyCode.q: "Q"
        case KeyCode.r: "R"
        case KeyCode.s: "S"
        case KeyCode.t: "T"
        case KeyCode.u: "U"
        case KeyCode.v: "V"
        case KeyCode.w: "W"
        case KeyCode.x: "X"
        case KeyCode.y: "Y"
        case KeyCode.z: "Z"
        case KeyCode.zero: "0"
        case KeyCode.one: "1"
        case KeyCode.two: "2"
        case KeyCode.three: "3"
        case KeyCode.four: "4"
        case KeyCode.five: "5"
        case KeyCode.six: "6"
        case KeyCode.seven: "7"
        case KeyCode.eight: "8"
        case KeyCode.nine: "9"
        case KeyCode.grave: "`"
        case KeyCode.minus: "-"
        case KeyCode.equal: "="
        case KeyCode.leftBracket: "["
        case KeyCode.rightBracket: "]"
        case KeyCode.backslash: "\\"
        case KeyCode.semicolon: ";"
        case KeyCode.quote: "'"
        case KeyCode.comma: ","
        case KeyCode.period: "."
        case KeyCode.slash: "/"
        case KeyCode.f1: "F1"
        case KeyCode.f2: "F2"
        case KeyCode.f3: "F3"
        case KeyCode.f4: "F4"
        case KeyCode.f5: "F5"
        case KeyCode.f6: "F6"
        case KeyCode.f7: "F7"
        case KeyCode.f8: "F8"
        case KeyCode.f9: "F9"
        case KeyCode.f10: "F10"
        case KeyCode.f11: "F11"
        case KeyCode.f12: "F12"
        case KeyCode.f18: "F18"
        case KeyCode.f19: "F19"
        default: "Key \(code)"
        }
    }
}

extension ModifierSet: Codable {
    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(UInt8.self))
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Stable identifier of a user-visible shortcut action.
public struct BindingID: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public static let switcherNext = BindingID("switcher.next")
    public static let switcherPrevious = BindingID("switcher.previous")
    /// Session-only bindings, registered while the switcher is open.
    public static let switcherCancel = BindingID("switcher.cancel")
    public static let switcherLeft = BindingID("switcher.left")
    public static let switcherRight = BindingID("switcher.right")
    public static let switcherClose = BindingID("switcher.close")

    public static let snapLeftHalf = BindingID("snap.leftHalf")
    public static let snapRightHalf = BindingID("snap.rightHalf")
    public static let snapTopHalf = BindingID("snap.topHalf")
    public static let snapBottomHalf = BindingID("snap.bottomHalf")
    public static let snapTopLeft = BindingID("snap.topLeft")
    public static let snapTopRight = BindingID("snap.topRight")
    public static let snapBottomLeft = BindingID("snap.bottomLeft")
    public static let snapBottomRight = BindingID("snap.bottomRight")
    public static let snapLeftThird = BindingID("snap.leftThird")
    public static let snapCenterThird = BindingID("snap.centerThird")
    public static let snapRightThird = BindingID("snap.rightThird")
    public static let snapLeftTwoThirds = BindingID("snap.leftTwoThirds")
    public static let snapRightTwoThirds = BindingID("snap.rightTwoThirds")
    public static let snapNextDisplay = BindingID("snap.nextDisplay")
    public static let snapPreviousDisplay = BindingID("snap.previousDisplay")
    public static let snapCenter = BindingID("snap.center")
    public static let snapAlmostMaximize = BindingID("snap.almostMaximize")
    public static let snapMaximize = BindingID("snap.maximize")
    public static let snapRestore = BindingID("snap.restore")

    public static let clipboardToggle = BindingID("clipboard.toggle")
    public static let menuBarToggle = BindingID("menuBar.toggle")
}
