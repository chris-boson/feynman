import XCTest
@testable import FeynmanCore

final class HeatingRodSearchTests: XCTestCase {
    /// A home network with the rod at one address and a web server that isn't a rod at another.
    private func network(rod: String) -> HTTPSend {
        { request in
            switch request.url!.host! {
            case rod: return (Data(#"{"device":"AC ELWA-E","power":0}"#.utf8), 200)
            case "192.0.2.1": return (Data("<html>".utf8), 200)
            default: throw URLError(.timedOut)
            }
        }
    }

    private func withStore(_ test: (SharedStore) async throws -> Void) async throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try await test(SharedStore(defaults: defaults))
    }

    func testFindsTheRodAtItsNewAddress() async {
        let found = await HeatingRodSearch.find(lastKnown: "192.0.2.11", inverter: "192.0.2.10", send: network(rod: "192.0.2.203"))
        XCTAssertEqual(found, "192.0.2.203")
        let missing = await HeatingRodSearch.find(lastKnown: "192.0.2.11", inverter: "192.0.2.10", send: network(rod: "192.0.3.5"))
        XCTAssertNil(missing)
    }

    func testAsksOnlyTheHomeNetwork() {
        let all = HeatingRodSearch.candidates(rod: "192.0.2.11", inverter: "192.0.2.10")
        XCTAssertEqual(all.count, 253)
        XCTAssertFalse(all.contains("192.0.2.10"))
        XCTAssertEqual(HeatingRodSearch.candidates(rod: "192.0.2.11", inverter: "inverter.local").first, "192.0.2.1")
        XCTAssertEqual(HeatingRodSearch.candidates(rod: "192.0.2.11:8099", inverter: "192.0.2.10:8099").first, "192.0.2.1:8099")
        XCTAssertEqual(HeatingRodSearch.candidates(rod: "rod.local", inverter: "inverter.local"), [])
    }

    func testRemembersTheNewAddress() async throws {
        try await withStore { store in
            store.save(DeviceHosts(inverter: "192.0.2.10", heatingRod: "192.0.2.11", blinds: "192.0.2.12"))
            let found = await store.searchRod(send: network(rod: "192.0.2.77"))
            XCTAssertEqual(found, "192.0.2.77")
            XCTAssertEqual(store.hosts, DeviceHosts(inverter: "192.0.2.10", heatingRod: "192.0.2.77", blinds: "192.0.2.12"))
        }
    }

    func testDoesNotSearchAllTheTime() async throws {
        try await withStore { store in
            store.save(DeviceHosts(inverter: "192.0.2.10", heatingRod: "192.0.2.11"))
            let start = Date(timeIntervalSince1970: 1_000_000)
            let first = await store.searchRod(now: start, send: network(rod: "none"))
            XCTAssertNil(first)
            let tooSoon = await store.searchRod(now: start.addingTimeInterval(300), send: network(rod: "192.0.2.77"))
            XCTAssertNil(tooSoon)
            let later = await store.searchRod(now: start.addingTimeInterval(601), send: network(rod: "192.0.2.77"))
            XCTAssertEqual(later, "192.0.2.77")
        }
    }
}
