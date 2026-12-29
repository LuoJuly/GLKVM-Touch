import XCTest
@testable import GLKVMTouch

final class DeviceToolsTests: XCTestCase {
    func testClipboardTypesOnlyPrintableSingleLines() throws {
        XCTAssertNil(ClipboardTransfer.text(""))
        let printable = String(decoding: Array(UInt8(32)...UInt8(126)), as: UTF8.self)
        for input in [printable, String(repeating: "x", count: 1024)] {
            guard case .type(let value) = try XCTUnwrap(ClipboardTransfer.text(input)) else {
                return XCTFail("Expected keyboard input")
            }
            XCTAssertEqual(value, input)
        }
        for input in ["中文 🖥", "send\n", "a\r\nb", "a\tb", "\u{7f}", String(repeating: "x", count: 1025)] {
            guard case .file(let name, let data) = try XCTUnwrap(ClipboardTransfer.text(input)) else {
                return XCTFail("Do not type control characters or truncate input")
            }
            XCTAssertEqual(name, "TEXT.TXT")
            XCTAssertEqual(data, Data(input.utf8))
        }
        XCTAssertNil(ClipboardTransfer.text(String(repeating: "x", count: ClipboardDisc.maximumDataLength + 1)))
    }

    func testTransferRequiresAnIdleDisconnectedDrive() {
        let ready: DeviceInfo = ["enabled": true, "drive": ["connected": false]]
        XCTAssertTrue(DeviceEndpoint.canAttachDisc(ready))
        for change: DeviceInfo in [["enabled": false], ["busy": true], ["online": false],
                                   ["drive": ["connected": true]], ["drive": DeviceInfo()]] {
            XCTAssertFalse(DeviceEndpoint.canAttachDisc(ready.merging(change) { _, value in value }))
        }
        XCTAssertFalse(DeviceEndpoint.canAttachDisc([:]))
        let drive: DeviceInfo = ["connected": true, "rw": false, "cdrom": true, "image": ["name": "test.iso"]]
        XCTAssertTrue(DeviceEndpoint.matchesReadOnlyDrive(["drive": drive], name: "test.iso", iso: true, connected: true))
        for change: DeviceInfo in [["connected": false], ["rw": true], ["cdrom": false], ["image": ["name": "other.iso"]]] {
            let state = ["drive": drive.merging(change) { _, value in value }]
            XCTAssertFalse(DeviceEndpoint.matchesReadOnlyDrive(state, name: "test.iso", iso: true, connected: true))
        }
    }

    func testHIDDeltaAndRelease() throws {
        var mapper = NativeHIDMapper()
        mapper.setRelative(true)
        let frame = try XCTUnwrap(mapper.handle(Command(op: "relative", x: -2, y: 8)).first)
        XCTAssertEqual(frame.binary, Data([4, 1, 254, 8]))
        XCTAssertEqual(frame.jsonObject["event_type"] as? String, "mouse_relative")
        XCTAssertTrue(mapper.handle(Command(op: "preview", x: 0.1, y: 0.3)).isEmpty)
        XCTAssertEqual(mapper.handle(Command(op: "down")), [.button(button:"left", down:true)])
        XCTAssertEqual(mapper.releaseHeld(), [.button(button:"left", down:false)])
        XCTAssertEqual(mapper.handle(Command(op:"relative", x:300)).count, 3)
        mapper.setRelative(false)
        XCTAssertTrue(mapper.handle(Command(op:"relative", y:3)).isEmpty)
        XCTAssertEqual(mapper.handle(Command(op:"point", x:1, y:1)).first?.binary.first, 3)
    }
    func testCapabilities() {
        let state = DeviceHID(["mouse":["outputs":["active":"usb", "available":["usb","usb_rel"]]],
                               "jiggler":["enabled":true, "active":false]])
        XCTAssertEqual(state.target(true), "usb_rel")
        XCTAssertEqual(state.jiggler, false)
        XCTAssertNil(DeviceHID([:]).target(false))
        XCTAssertNil(DeviceHID([:]).jiggler)
        XCTAssertEqual(DeviceEndpoint.mac("10-ab-09-0e-af-22"), "10:AB:09:0E:AF:22")
        XCTAssertNil(DeviceEndpoint.mac("invalid"))
        XCTAssertFalse(DeviceEndpoint.validImage("../x.iso"))
        XCTAssertTrue(DeviceEndpoint.validImage("boot/恢复.iso"))
        XCTAssertThrowsError(try DeviceEndpoint.result(Data(#"{"ok":false}"#.utf8), 200))
    }
    func testOfferDirections() {
        let offer = "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendrecv\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendonly\r\n"
        XCTAssertTrue(SessionMedia.supports("audio", sending:false, sdp:offer))
        XCTAssertFalse(SessionMedia.supports("video", sending:false, sdp:offer))
        XCTAssertTrue(SessionMedia.supports("video", sending:true, sdp:offer))
        var options = SessionMedia(sound:true, microphone:true, camera:true)
        options.stopCapture()
        XCTAssertFalse(options.captures)
        XCTAssertTrue(options.sound)
    }
    func testLocalNames() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let first = try XCTUnwrap(Cloud.localURL("192.168.1.1"))
        let second = try XCTUnwrap(Cloud.localURL("office.local"))
        LocalSession.save(first, name:"a", in:defaults)
        LocalSession.save(second, name:"b", in:defaults)
        LocalSession.save(first, name:"c", in:defaults)
        XCTAssertEqual(LocalSession.list(in:defaults).map(\.name), ["c","b"])
        LocalSession.save(second, name:nil, in:defaults)
        XCTAssertEqual(LocalSession.list(in:defaults).count, 1)
    }
}
