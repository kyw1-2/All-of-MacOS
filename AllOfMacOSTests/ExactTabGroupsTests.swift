import JavaScriptCore
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class ExactTabGroupsTests: XCTestCase {
    private func tab(_ id: Int, _ url: String) -> OpenTab {
        OpenTab(browserID: "fake", browser: "Fake", session: "one", windowID: "1", tabID: String(id),
                window: 1, index: id, title: "Example", url: url)
    }

    func testExactOrderAndOneObservationPerTab() {
        let a = "https://example.org/a?b=2&c=3#1", b = "https://example.org/b"
        let input = [tab(1,a), tab(2,b), tab(1,a), tab(3,b), tab(4,a), tab(5,b)]
        let result = ExactTabGroups.groups(input)
        XCTAssertEqual(result.map(\.host), ["example.org/a", "example.org/b"])
        XCTAssertEqual(result.map { $0.tabs.count }, [2,3])
        XCTAssertEqual(result.first?.tabs.map(\.tabID), ["1","4"])
    }

    func testDoNotConflateAddresses() {
        let suffixes = ["/a?b=2&c=3", "/a?c=3&b=2", "/a#1", "/a#2", "/a", "/a/", "/A", "/%61", ":443/a"]
        var tabs = suffixes.enumerated().map { tab($0.offset + 1, "https://example.org" + $0.element) }
        for invalid in ["file:///tmp/x", "https://person@example.org", "chrome://settings"] {
            tabs += [tab(20,invalid), tab(21,invalid)]
        }
        XCTAssertTrue(ExactTabGroups.groups(tabs).isEmpty)
    }

    // The real query, but only JavaScript objects. No Apple events.
    private func context() throws -> JSContext {
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("""
        const ObjC = {import:()=>{}, unwrap:x=>x};
        const $ = {NSRunningApplication:{runningApplicationWithProcessIdentifier:()=>(
            {bundleIdentifier:'fake', launchDate:{timeIntervalSince1970:1}})}};
        let reads = 0, shown = 0;
        const hidden = mode => ({mode:()=>mode, get tabs(){reads++; throw Error()}});
        const tab = {id:()=>5, url:()=>'https://example.org/page'};
        const tabs = [tab];
        tabs.id = ()=>[5]; tabs.title = ()=>['Example']; tabs.url = ()=>[tab.url()];
        const normal = {mode:()=>'normal', id:()=>3, tabs, activeTab:()=>tab};
        const windows = [hidden('incognito'),hidden(null),normal];
        const Application = ()=>({running:()=>true, windows:()=>windows, activate:()=>shown++});
        const request = {action:'read', pid:2, start:1, bundle:'fake'};
        """ + "\n" + NormalWindowTabReader.script)
        XCTAssertNil(js.exception)
        return js
    }

    func testPrivateAndUnknownModesReadNothing() throws {
        let js = try context()
        XCTAssertEqual(js.evaluateScript("runQuery(request).windows.length")?.toInt32(), 1)
        XCTAssertEqual(js.evaluateScript("runQuery(request).failed")?.toInt32(), 1)
        XCTAssertEqual(js.evaluateScript("reads")?.toInt32(), 0)
    }

    func testShowChecksSessionWindowPositionAndURL() throws {
        let js = try context()
        js.evaluateScript("Object.assign(request,{action:'show', window:'3', tab:'5', number:3, index:1, url:tab.url()})")
        for change in ["start:2", "number:2", "window:'4'", "index:3", "tab:'6'", "url:'https://example.org/other'"] {
            XCTAssertEqual(js.evaluateScript("runQuery(Object.assign({},request,{\(change)})).status")?.toString(), "changed")
        }
        XCTAssertEqual(js.evaluateScript("shown")?.toInt32(), 0)
        XCTAssertEqual(js.evaluateScript("runQuery(request).status")?.toString(), "shown")
    }
}
