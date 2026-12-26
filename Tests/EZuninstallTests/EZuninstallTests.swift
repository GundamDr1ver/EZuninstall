import AppKit
import Carbon
import SwiftUI
import XCTest
@testable import EZuninstall

final class AppBoundaryTests: XCTestCase {
    func testNameKeyNormalizesCaseAndDiacritics() {
        XCTAssertEqual(nameKey("IINA.app"), nameKey("iina"))
        XCTAssertEqual(nameKey("Café.app"), nameKey("cafe\u{301}"))
        XCTAssertEqual(nameKey("  Demo.app  "), "demo")
    }

    func testAllowedAppRequiresWritableNonNestedNonSymlinkBundle() throws {
        let root = URL(fileURLWithPath: "/Applications")
        XCTAssertFalse(allowedApp(URL(fileURLWithPath: "/ApplicationsOther/Test.app"), roots: [root]))
        XCTAssertFalse(allowedApp(URL(fileURLWithPath: "/System/Applications/Test.app"), roots: [root]))
        XCTAssertFalse(allowedApp(URL(fileURLWithPath: "/Applications/Parent.app/Contents/Child.app"), roots: [root]))
        XCTAssertFalse(allowedApp(URL(fileURLWithPath: "/Applications/Test.txt"), roots: [root]))
        let own = root.appendingPathComponent("Self.app")
        XCTAssertFalse(allowedApp(own, roots: [root], ownURL: own))

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("ezuninstall-boundary-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: temporary) }
        let apps = temporary.appendingPathComponent("Applications")
        let outside = temporary.appendingPathComponent("Outside.app")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let link = apps.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertFalse(allowedApp(link, roots: [apps]))

        let real = apps.appendingPathComponent("Real.app")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        XCTAssertTrue(allowedApp(real, roots: [apps]))
    }

    func testCatalogOnlyResolvesUnambiguousNames() {
        var catalog = AppCatalog(roots: [])
        let first = URL(fileURLWithPath: "/Applications/Test.app")
        catalog.names["test"] = [first]
        XCTAssertEqual(catalog.resolve("Test.app"), first)

        catalog.names["test"]!.insert(URL(fileURLWithPath: "/Users/Shared/Test.app"))
        XCTAssertNil(catalog.resolve("test"))
    }

    func testCatalogScansTemporaryApplicationFolder() throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("ezuninstall-catalog-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: temporary) }
        let app = temporary.appendingPathComponent("Sample.app")
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true
        )
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.sample",
            "CFBundleName": "Sample",
            "CFBundleDisplayName": "Sample Demo",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))

        let catalog = AppCatalog(roots: [temporary])
        XCTAssertEqual(catalog.resolve("Sample Demo")?.lastPathComponent, "Sample.app")
        XCTAssertEqual(catalog.resolve("sample.app")?.lastPathComponent, "Sample.app")
    }

    func testButtonFramePrefersInlineAndFallsBackBelowWindow() {
        let row = CGRect(x: 100, y: 200, width: 600, height: 56)
        let window = CGRect(x: 100, y: 100, width: 640, height: 400)
        let inline = buttonFrame(row: row, labelEnd: 260, hintStart: 570, window: window)
        XCTAssertLessThan(inline.maxX, 570)
        XCTAssertGreaterThan(inline.minX, 260)
        XCTAssertTrue(row.contains(inline))
        XCTAssertEqual(inline.width, 68, accuracy: 0.001)

        let fallback = buttonFrame(row: row, labelEnd: 550, hintStart: 570, window: window)
        XCTAssertGreaterThan(fallback.minY, window.maxY)
        XCTAssertEqual(fallback.width, 154, accuracy: 0.001)
    }

    func testLoginLaunchDetection() {
        XCTAssertFalse(isLoginLaunch(nil))
        let manual = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        XCTAssertFalse(isLoginLaunch(manual))
        manual.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )
        XCTAssertTrue(isLoginLaunch(manual))

        let reopen = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        reopen.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )
        XCTAssertFalse(isLoginLaunch(reopen))
    }

    func testAppInfoReadsPlistAndBundlePath() throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("ezuninstall-info-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: temporary) }
        let app = temporary.appendingPathComponent("Example Demo.app")
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true
        )
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.demo",
            "CFBundleName": "ExampleDemo",
            "CFBundleDisplayName": "Example Demo",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))

        let info = try XCTUnwrap(AppInfo.read(from: app.path))
        XCTAssertEqual(info.bundleID, "com.example.demo")
        XCTAssertEqual(info.displayName, "Example Demo")
        XCTAssertEqual(info.fileBase, "Example Demo")
        XCTAssertTrue(info.names.contains("Example Demo"))
        XCTAssertTrue(info.names.contains("ExampleDemo"))

        XCTAssertEqual(AppInfo.appBundlePath(in: app.path + "/Contents/MacOS/helper"), app.path)
        XCTAssertNil(AppInfo.appBundlePath(in: temporary.path))

        let missing = temporary.appendingPathComponent("Missing.app")
        XCTAssertNil(AppInfo.read(from: missing.path))
    }
}

final class LeftoverScannerTests: XCTestCase {
    private func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func testScanFindsBundleIDNameVendorAndContainerLeftovers() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ezuninstall-scan-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let systemLibrary = root.appendingPathComponent("system-library")
        let tempCache = root.appendingPathComponent("tmp-cache")

        let homeDirectories = [
            "Library/Application Support/com.acme.demo",
            "Library/Application Support/Example Demo",
            "Library/Application Support/Acme/Demo",
            "Library/Application Support/CrashReporter/Example Demo",
            "Library/Application Support/Unrelated",
            "Library/Application Support/Acme/Other",
            "Library/Caches/com.acme.demo.helper",
            "Library/Caches/OtherDemo",
            "Library/Caches/com.acme.demoOther",
            "Library/Preferences/com.acme.demo.plist",
            "Library/Preferences/ByHost/com.acme.demo.Hash.plist",
            "Library/Containers/com.acme.demo",
            "Library/Group Containers/group.com.acme.demo",
            "Library/Logs/Example Demo.log",
            "Library/LaunchAgents/com.acme.demo.plist",
            "Library/Logs/Other",
            ".config/demo",
            ".config/other",
        ]
        for relative in homeDirectories {
            try makeDirectory(home.appendingPathComponent(relative))
        }
        let systemDirectory = systemLibrary.appendingPathComponent("Application Support/com.acme.demo")
        try makeDirectory(systemDirectory)
        try makeDirectory(systemLibrary.appendingPathComponent("Logs/Other"))
        try makeDirectory(tempCache.appendingPathComponent("com.acme.demo.cache"))
        try makeDirectory(tempCache.appendingPathComponent("Demo"))

        let app = AppInfo(
            bundleID: "com.acme.demo", displayName: "Demo", fileBase: "Demo",
            names: ["Demo", "Example Demo"], path: "/Applications/Demo.app"
        )
        let environment = LeftoverScanner.Environment(
            home: home.path, systemLibrary: systemLibrary.path, tempDirectories: [tempCache.path]
        )
        let results = Set(LeftoverScanner.scan(app, environment: environment))
        let expected = Set([
            home.appendingPathComponent("Library/Application Support/com.acme.demo"),
            home.appendingPathComponent("Library/Application Support/Example Demo"),
            home.appendingPathComponent("Library/Application Support/Acme/Demo"),
            home.appendingPathComponent("Library/Application Support/CrashReporter/Example Demo"),
            home.appendingPathComponent("Library/Caches/com.acme.demo.helper"),
            home.appendingPathComponent("Library/Preferences/com.acme.demo.plist"),
            home.appendingPathComponent("Library/Preferences/ByHost/com.acme.demo.Hash.plist"),
            home.appendingPathComponent("Library/Containers/com.acme.demo"),
            home.appendingPathComponent("Library/Group Containers/group.com.acme.demo"),
            home.appendingPathComponent("Library/Logs/Example Demo.log"),
            home.appendingPathComponent("Library/LaunchAgents/com.acme.demo.plist"),
            home.appendingPathComponent(".config/demo"),
            systemDirectory,
            tempCache.appendingPathComponent("com.acme.demo.cache"),
        ].map(\.path))

        XCTAssertEqual(results, expected)
        XCTAssertFalse(results.contains(home.appendingPathComponent("Library/Application Support/Unrelated").path))
        XCTAssertFalse(results.contains(home.appendingPathComponent("Library/Caches/Demo").path))
        XCTAssertFalse(results.contains(tempCache.appendingPathComponent("Demo").path))
    }

    func testSizeReportsFileAndDirectoryBytes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ezuninstall-size-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("folder")
        try makeDirectory(directory)
        let file = directory.appendingPathComponent("data.bin")
        try Data(repeating: 7, count: 16_384).write(to: file)

        XCTAssertGreaterThan(LeftoverScanner.size(of: file.path), 0)
        XCTAssertGreaterThan(LeftoverScanner.size(of: directory.path), 0)
        XCTAssertEqual(LeftoverScanner.size(of: root.appendingPathComponent("missing").path), 0)
    }
}

final class MonitoringSummaryTests: XCTestCase {
    func testBothMonitorsAreRunning() {
        let summary = MonitoringSummary(
            trashEnabled: true, spotlightEnabled: true, accessibilityTrusted: true
        )
        XCTAssertEqual(summary.enabledCount, 2)
        XCTAssertEqual(summary.runningCount, 2)
        XCTAssertEqual(summary.tone, .active)
        XCTAssertEqual(summary.title, "两项监测正在运行")
        XCTAssertEqual(summary.counterCaption, "运行中")
    }

    func testTrashMonitorRunsWhileSpotlightWaitsForPermission() {
        let summary = MonitoringSummary(
            trashEnabled: true, spotlightEnabled: true, accessibilityTrusted: false
        )
        XCTAssertEqual(summary.enabledCount, 2)
        XCTAssertEqual(summary.runningCount, 1)
        XCTAssertEqual(summary.tone, .partial)
        XCTAssertEqual(summary.title, "废纸篓监测正在运行")
        XCTAssertTrue(summary.detail.contains("等待辅助功能授权"))
    }

    func testDisabledSpotlightIsReportedSeparately() {
        let summary = MonitoringSummary(
            trashEnabled: true, spotlightEnabled: false, accessibilityTrusted: true
        )
        XCTAssertEqual(summary.runningCount, 1)
        XCTAssertEqual(summary.title, "废纸篓监测正在运行")
        XCTAssertTrue(summary.detail.contains("已关闭"))
    }

    func testPausingBothMonitorsShowsPausedState() {
        let summary = MonitoringSummary(
            trashEnabled: false, spotlightEnabled: false, accessibilityTrusted: false
        )
        XCTAssertEqual(summary.enabledCount, 0)
        XCTAssertEqual(summary.runningCount, 0)
        XCTAssertEqual(summary.tone, .paused)
        XCTAssertEqual(summary.title, "监测已暂停")
    }
}
