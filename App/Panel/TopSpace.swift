import Foundation

/// A window-server space above the one Alcove draws in.
///
/// Alcove keeps its windows in a private space of level 400, and a space decides before a window level
/// does. This is private API, so every step may be missing: then the panel stays an ordinary window,
/// which works but is covered by whatever Alcove draws.
nonisolated final class TopSpace {
    private static let level: Int32 = 401

    private let functions: Functions
    private let connection: Int32
    private let space: UInt64

    init?() {
        guard let functions = Functions() else { return nil }
        connection = functions.mainConnection()
        // Any other flag makes Finder draw desktop icons in the space.
        space = functions.create(connection, 1, nil)
        self.functions = functions
        guard space != 0 else { return nil }
        _ = functions.setLevel(connection, space, Self.level)
        // Levels the system does not like are silently ignored.
        guard functions.level(connection, space) == Self.level else {
            functions.destroy(connection, space)
            return nil
        }
        functions.show(connection, [space] as CFArray)
    }

    deinit {
        functions.destroy(connection, space)
    }

    func add(windowNumber: Int) {
        functions.addWindows(connection, [windowNumber] as CFArray, [space] as CFArray)
    }

    func remove(windowNumber: Int) {
        functions.removeWindows(connection, [windowNumber] as CFArray, [space] as CFArray)
    }

    private struct Functions {
        let mainConnection: @convention(c) () -> Int32
        let create: @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
        let destroy: @convention(c) (Int32, UInt64) -> Void
        let setLevel: @convention(c) (Int32, UInt64, Int32) -> Int32
        let level: @convention(c) (Int32, UInt64) -> Int32
        let show: @convention(c) (Int32, CFArray) -> Void
        let addWindows: @convention(c) (Int32, CFArray, CFArray) -> Void
        let removeWindows: @convention(c) (Int32, CFArray, CFArray) -> Void

        init?() {
            func find<Function>(_ name: String, as type: Function.Type) -> Function? {
                let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
                return dlsym(defaultHandle, name).map { unsafeBitCast($0, to: type) }
            }
            guard let mainConnection = find("CGSMainConnectionID", as: (@convention(c) () -> Int32).self),
                  let create = find("CGSSpaceCreate", as: (@convention(c) (Int32, Int32, CFDictionary?) -> UInt64).self),
                  let destroy = find("CGSSpaceDestroy", as: (@convention(c) (Int32, UInt64) -> Void).self),
                  let setLevel = find("CGSSpaceSetAbsoluteLevel", as: (@convention(c) (Int32, UInt64, Int32) -> Int32).self),
                  let level = find("CGSSpaceGetAbsoluteLevel", as: (@convention(c) (Int32, UInt64) -> Int32).self),
                  let show = find("CGSShowSpaces", as: (@convention(c) (Int32, CFArray) -> Void).self),
                  let addWindows = find("CGSAddWindowsToSpaces", as: (@convention(c) (Int32, CFArray, CFArray) -> Void).self),
                  let removeWindows = find("CGSRemoveWindowsFromSpaces", as: (@convention(c) (Int32, CFArray, CFArray) -> Void).self)
            else { return nil }
            self.mainConnection = mainConnection
            self.create = create
            self.destroy = destroy
            self.setLevel = setLevel
            self.level = level
            self.show = show
            self.addWindows = addWindows
            self.removeWindows = removeWindows
        }
    }
}
