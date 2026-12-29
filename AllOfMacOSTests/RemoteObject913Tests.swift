import Foundation
import XCTest
@testable import AOMCore

final class RemoteObject913Tests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func reply(_ code: Int = 200, _ headers: [String: String] = [:]) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(URL(string: "https://example.invalid/object")),
                                      statusCode: code, httpVersion: nil, headerFields: headers))
    }

    func testFullDownloadRefusesPartialAndShortResponses() throws {
        let root = try folder(), target = root.appendingPathComponent("보고서📄")
        for response in try [reply(206, ["Content-Range": "bytes 0-1/9"]), reply(204), reply(200, ["Content-Length": "9"])] {
            let temp = root.appendingPathComponent(UUID().uuidString)
            try Data("old".utf8).write(to: target)
            try Data("ab".utf8).write(to: temp)
            XCTAssertThrowsError(try RemoteHTTPPolicy.place(temp, at: target, from: response))
            XCTAssertEqual(try Data(contentsOf: target), Data("old".utf8))
            XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        }
        let empty = root.appendingPathComponent("empty")
        try Data().write(to: empty)
        try RemoteHTTPPolicy.place(empty, at: target, from: reply(200, ["Content-Length": "0"]))
        XCTAssertEqual(try Data(contentsOf: target), Data())
    }

    func testFailedInstallNeverUnlinksTheExistingFileOrDirectory() throws {
        let root = try folder(), target = root.appendingPathComponent("old")
        let bytes = Data("original".utf8)
        try bytes.write(to: target)
        XCTAssertThrowsError(try RemoteHTTPPolicy.place(root.appendingPathComponent("missing"), at: target, from: reply()))
        XCTAssertEqual(try Data(contentsOf: target), bytes)
        let dir = root.appendingPathComponent("kept", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let child = dir.appendingPathComponent("child")
        try bytes.write(to: child)
        let temp = root.appendingPathComponent("new")
        try bytes.write(to: temp)
        XCTAssertThrowsError(try RemoteHTTPPolicy.place(temp, at: dir, from: reply()))
        XCTAssertEqual(try Data(contentsOf: child), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
    }
}
