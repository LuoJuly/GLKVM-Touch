import XCTest
import Foundation
@testable import GLKVMTouch

private final class FakeDeviceTransport: NativeDeviceTransport {
    var requests: [URLRequest] = []
    let handler: (URLRequest) throws -> (Data, HTTPURLResponse)

    init(handler: @escaping (URLRequest) throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return try handler(request)
    }

    func close() {}
}

private let relayEntryString = "https://desk.glkvm.cn/remote?token=cloud-secret&device=AA%3ABB#frag"

private func makeResponse(_ request: URLRequest, _ status: Int,
                          headers: [String: String] = [:]) throws -> HTTPURLResponse {
    try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: status,
                                  httpVersion: "HTTP/1.1", headerFields: headers))
}

private func jsonData(_ object: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}

private func cookieValues(_ request: URLRequest) -> Set<String> {
    let header = request.value(forHTTPHeaderField: "Cookie") ?? ""
    return Set(header.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) })
}

private func loginOutcome(_ result: Result<String, NativeSessionError>) -> String {
    switch result {
    case .success(let token): return "ok:\(token)"
    case .failure(let error): return "err:\(error)"
    }
}

final class DeviceAuthTests: XCTestCase {
    func testRelayBootstrapLoginCookiesAndTURNPropagation() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        XCTAssertEqual(endpoint.relayEntry?.absoluteString,
                       "https://desk.glkvm.cn/remote?token=cloud-secret&device=AA%3ABB")
        let deviceToken = "device-token"
        var call = 0
        let transport = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            call += 1
            if call > 1 {
                XCTAssertFalse(url.absoluteString.contains("cloud-secret"))
            }
            switch call {
            case 1:
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(url.absoluteString,
                               "https://desk.glkvm.cn/remote?token=cloud-secret&device=AA%3ABB")
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                XCTAssertNil(request.value(forHTTPHeaderField: "token"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.httpBody)
                let headers = ["Set-Cookie":
                    "route=alpha; Path=/; Secure; HttpOnly, session=beta; Path=/; Max-Age=60"]
                return (Data(), try makeResponse(request, 200, headers: headers))
            case 2:
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(url.absoluteString, "https://desk.glkvm.cn/api/init/is_inited")
                XCTAssertNil(url.query)
                XCTAssertNil(request.value(forHTTPHeaderField: "token"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.httpBody)
                let cookies = cookieValues(request)
                XCTAssertTrue(cookies.contains("route=alpha"))
                XCTAssertTrue(cookies.contains("session=beta"))
                XCTAssertFalse(cookies.contains { $0.hasPrefix("auth_token=") })
                let data = try jsonData(["ok": true, "result": ["is_inited": true]])
                return (data, try makeResponse(request, 200))
            case 3:
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(url.absoluteString, "https://desk.glkvm.cn/api/auth/login")
                XCTAssertNil(request.url?.query)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://desk.glkvm.cn")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://desk.glkvm.cn/")
                let cookies = cookieValues(request)
                XCTAssertTrue(cookies.contains("route=alpha"))
                XCTAssertTrue(cookies.contains("session=beta"))
                XCTAssertFalse(cookies.contains { $0.hasPrefix("auth_token=") })
                XCTAssertFalse(cookies.contains { $0.contains("cloud-secret") })
                let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                XCTAssertTrue(body.contains("user=admin&passwd="))
                let data = try jsonData(["ok": true, "result": ["token": deviceToken, "expire": 0]])
                let headers = ["Set-Cookie": "auth_token=ignored; Path=/, postroute=gamma; Path=/"]
                return (data, try makeResponse(request, 200, headers: headers))
            case 4:
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(url.absoluteString, "https://desk.glkvm.cn/api/turn/get_turn")
                XCTAssertNil(request.url?.query)
                XCTAssertEqual(request.value(forHTTPHeaderField: "token"), deviceToken)
                let cookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
                XCTAssertEqual(cookieHeader.components(separatedBy: "auth_token=").count, 2)
                let cookies = cookieValues(request)
                XCTAssertTrue(cookies.contains("route=alpha"))
                XCTAssertTrue(cookies.contains("session=beta"))
                XCTAssertTrue(cookies.contains("postroute=gamma"))
                XCTAssertTrue(cookies.contains("auth_token=\(deviceToken)"))
                XCTAssertFalse(cookies.contains("auth_token=ignored"))
                let data = try jsonData(["ok": true, "result": [
                    "uris": ["turn:relay.example:3478"], "username": "u", "password": "p"
                ]])
                return (data, try makeResponse(request, 200))
            default:
                XCTFail("unexpected request \(call)")
                return (Data(), try makeResponse(request, 500))
            }
        }
        let client = NativeKVMDClient(endpoint: endpoint, transport: transport)
        let token = try await client.login(password: "admin-pass")
        XCTAssertEqual(token, deviceToken)
        XCTAssertEqual(transport.requests.count, 3)
        let servers = await client.turnServers()
        XCTAssertEqual(servers.count, 1)
        XCTAssertEqual(servers.first?.urls, ["turn:relay.example:3478"])
        XCTAssertEqual(transport.requests.count, 4)
        let wsURL = try XCTUnwrap(URL(string: "wss://desk.glkvm.cn/api/ws?auth_token=\(deviceToken)&stream=false"))
        let wsCookie = client.routingCookie(for: wsURL) ?? ""
        let wsValues = Set(wsCookie.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) })
        XCTAssertTrue(wsValues.contains("route=alpha"))
        XCTAssertTrue(wsValues.contains("session=beta"))
        XCTAssertTrue(wsValues.contains("postroute=gamma"))
        XCTAssertFalse(wsCookie.contains("auth_token"))
        XCTAssertNil(client.routingCookie(for: URL(string: "https://evil.example/api/ws")!))
        for request in transport.requests.dropFirst() {
            let all = "\(request.url?.absoluteString ?? "") \(request.value(forHTTPHeaderField: "Cookie") ?? "")"
            XCTAssertFalse(all.contains("cloud-secret"))
            XCTAssertFalse(all.contains("ignored"))
        }
        client.close()
    }

    func testCookieJarScopesPathDomainExpirySecureAndExcludesAuthToken() throws {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let jar = NativeCookieJar(now: { now })
        let entry = try XCTUnwrap(URL(string: "https://desk.glkvm.cn/remote/start?x=1"))
        jar.absorb(headers: [
            "auth_token=secret; Path=/",
            "route=abc; Path=/remote; Secure",
            "good=2; Domain=.desk.glkvm.cn; Path=/",
            "wide=1; Path=/; Max-Age=1",
            "bad=3; Domain=evil.example; Path=/",
            "parent=4; Domain=glkvm.cn; Path=/"
        ], for: entry)
        let remote = jar.cookieHeader(for: try XCTUnwrap(URL(string: "wss://desk.glkvm.cn/remote/page"))) ?? ""
        let remoteValues = Set(remote.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) })
        XCTAssertTrue(remoteValues.contains("route=abc"))
        XCTAssertTrue(remoteValues.contains("good=2"))
        XCTAssertTrue(remoteValues.contains("wide=1"))
        XCTAssertFalse(remoteValues.contains("auth_token=secret"))
        XCTAssertFalse(remote.contains("bad=3"))
        XCTAssertFalse(remote.contains("parent=4"))
        let api = jar.cookieHeader(for: try XCTUnwrap(URL(string: "wss://desk.glkvm.cn/api/ws?auth_token=x"))) ?? ""
        XCTAssertFalse(api.contains("route=abc"))
        XCTAssertTrue(api.contains("good=2"))
        XCTAssertFalse(api.contains("secret"))
        now = now.addingTimeInterval(2)
        let expired = jar.cookieHeader(for: try XCTUnwrap(URL(string: "https://desk.glkvm.cn/remote/page"))) ?? ""
        XCTAssertFalse(expired.contains("wide=1"))
        XCTAssertNil(jar.cookieHeader(for: try XCTUnwrap(URL(string: "http://desk.glkvm.cn/remote/page"))))
        XCTAssertNil(jar.cookieHeader(for: try XCTUnwrap(URL(string: "https://other.example/remote/page"))))
        jar.clear()
        XCTAssertNil(jar.cookieHeader(for: try XCTUnwrap(URL(string: "https://desk.glkvm.cn/remote/page"))))
        let combined = NativeSetCookieParser.parse(
            headers: ["a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT, b=2"],
            requestURL: try XCTUnwrap(URL(string: "https://desk.glkvm.cn/x")),
            now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(combined.map { $0.name }, ["a", "b"])
        XCTAssertEqual(combined.map { $0.value }, ["1", "2"])
        let noAttrs = NativeSetCookieParser.parse(
            headers: ["a=1, b=2"], requestURL: try XCTUnwrap(URL(string: "https://desk.glkvm.cn/x")),
            now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(noAttrs.map { $0.name }, ["a", "b"])
    }

    func testRelayRedirectQueryPrefixCookiesAndPrefixedEndpoints() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        let transport = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            switch url.path {
            case "/remote":
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(url.query, "token=cloud-secret&device=AA%3ABB")
                return (Data(), try makeResponse(request, 302, headers: [
                    "Location": "/access/device/index.html?secret=redirect-query%2Fkeep",
                    "Set-Cookie": "cloud-session=parent-session; Domain=.glkvm.cn; Path=/access/device; Secure, route=step; Path=/access/device; Secure"
                ]))
            case "/access/device/index.html":
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(url.absoluteString,
                               "https://desk.glkvm.cn/access/device/index.html?secret=redirect-query%2Fkeep")
                XCTAssertEqual(cookieValues(request), Set(["route=step", "cloud-session=parent-session"]))
                XCTAssertNil(request.value(forHTTPHeaderField: "token"))
                return (Data(), try makeResponse(request, 200))
            case "/access/device/api/init/is_inited":
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(url.query)
                XCTAssertEqual(cookieValues(request), Set(["route=step", "cloud-session=parent-session"]))
                XCTAssertNil(request.value(forHTTPHeaderField: "token"))
                return (try jsonData(["ok": true, "result": ["is_inited": false, "country_code": "CN"]]),
                        try makeResponse(request, 200))
            case "/access/device/api/auth/login":
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertNil(url.query)
                XCTAssertEqual(cookieValues(request), Set(["route=step", "cloud-session=parent-session"]))
                XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://desk.glkvm.cn")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"),
                               "https://desk.glkvm.cn/access/device/")
                return (try jsonData(["ok": true, "result": ["token": "token-after-redirect"]]),
                        try makeResponse(request, 200))
            case "/access/device/api/turn/get_turn":
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.value(forHTTPHeaderField: "token"), "token-after-redirect")
                let cookies = cookieValues(request)
                XCTAssertTrue(cookies.contains("route=step"))
                XCTAssertTrue(cookies.contains("cloud-session=parent-session"))
                XCTAssertTrue(cookies.contains("auth_token=token-after-redirect"))
                return (try jsonData(["ok": true, "result": ["uris": ["turn:x"]]]),
                        try makeResponse(request, 200))
            default:
                XCTFail("unexpected path \(url.path)")
                return (Data(), try makeResponse(request, 404))
            }
        }
        let client = NativeKVMDClient(endpoint: endpoint, transport: transport)
        let token = try await client.login(password: "secret-pass")
        XCTAssertEqual(token, "token-after-redirect")
        XCTAssertEqual(client.endpoint.routePrefix, "/access/device/")
        XCTAssertEqual(client.endpoint.httpURL(path: "/api/auth/login")?.path,
                       "/access/device/api/auth/login")
        XCTAssertEqual(client.endpoint.websocketURL(path: "/api/ws", token: token)?.path,
                       "/access/device/api/ws")
        XCTAssertEqual(client.endpoint.websocketURL(path: "/api/media/ws", token: token)?.path,
                       "/access/device/api/media/ws")
        XCTAssertEqual(client.endpoint.websocketURL(path: "/janus/ws", token: token)?.path,
                       "/access/device/janus/ws")
        XCTAssertEqual(client.endpoint.refererString, "https://desk.glkvm.cn/access/device/")
        let wsURL = try XCTUnwrap(client.endpoint.websocketURL(path: "/api/ws", token: token))
        let wsCookie = client.routingCookie(for: wsURL) ?? ""
        XCTAssertTrue(wsCookie.contains("route=step"))
        XCTAssertTrue(wsCookie.contains("cloud-session=parent-session"))
        XCTAssertFalse(wsCookie.contains("auth_token"))
        let servers = await client.turnServers()
        XCTAssertEqual(servers.first?.urls, ["turn:x"])
        XCTAssertEqual(transport.requests.count, 5)
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "POST" }.count, 1)
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "GET" }.count, 4)
        client.close()
    }

    func testCookieJarCloudSessionParentNarrowedAndEmptyMaxAgeRemoval() throws {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let jar = NativeCookieJar(now: { now })
        let entry = try XCTUnwrap(URL(string: "https://desk.glkvm.cn/remote/start?x=1"))
        jar.absorb(headers: [
            "route=abc; Path=/remote; Secure",
            "cloud-session=parent-session; Domain=.glkvm.cn; Path=/remote/start; Secure",
            "other=evil; Domain=.glkvm.cn; Path=/",
            "auth_token=parent-token; Domain=.glkvm.cn; Path=/"
        ], for: entry)
        let desk = jar.cookieHeader(for: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/remote/start/api"))) ?? ""
        XCTAssertTrue(desk.contains("route=abc"))
        XCTAssertTrue(desk.contains("cloud-session=parent-session"))
        XCTAssertFalse(desk.contains("other=evil"))
        XCTAssertFalse(desk.contains("auth_token"))
        XCTAssertNil(jar.cookieHeader(for: try XCTUnwrap(URL(string:
            "https://other.glkvm.cn/remote/start/api"))))
        XCTAssertNil(jar.cookieHeader(for: try XCTUnwrap(URL(string:
            "https://api.glkvm.cn/remote/start/api"))))
        XCTAssertEqual(jar.cookieFlags(for: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/remote/start/api"))).routeCookie, true)
        XCTAssertEqual(jar.cookieFlags(for: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/remote/start/api"))).cloudSession, true)
        jar.absorb(headers: [
            "cloud-session=; Domain=.glkvm.cn; Path=/remote/start; Max-Age="
        ], for: entry)
        let removed = jar.cookieHeader(for: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/remote/start/api"))) ?? ""
        XCTAssertFalse(removed.contains("cloud-session"))
        XCTAssertTrue(removed.contains("route=abc"))
        now = now.addingTimeInterval(60)
        jar.absorb(headers: ["route=abc; Path=/remote; Secure; Max-Age=0"], for: entry)
        XCTAssertNil(jar.cookieHeader(for: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/remote/start/api"))))
    }

    func testRedirectAndRoutePrefixSafetyRejectsAmbiguityAndTraversal() throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        let current = try XCTUnwrap(URL(string: "https://desk.glkvm.cn/remote?token=old"))
        let explicit = try XCTUnwrap(NativeRelayBootstrap.redirectURL(
            "/access/device/index.html?x=a%2Fb#frag", relativeTo: current, endpoint: endpoint))
        XCTAssertEqual(explicit.absoluteString, "https://desk.glkvm.cn/access/device/index.html?x=a%2Fb")
        XCTAssertNil(explicit.fragment)
        for bad in ["https://evil.example/x", "http://desk.glkvm.cn/x", "https://user@desk.glkvm.cn/x",
                    "https://desk.glkvm.cn:8443/x", "//evil.example/x", "//desk.glkvm.cn/x",
                    "\\\\evil.example\\x", "https://desk.glkvm.cn\\@evil/x",
                    "https://desk.glkvm.cn/a%5cb", "#fragment", ""] {
            XCTAssertNil(NativeRelayBootstrap.redirectURL(bad, relativeTo: current, endpoint: endpoint), bad)
        }
        XCTAssertEqual(NativeEndpoint.directoryPrefix(from: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/access/device/index.html?x=1"))), "/access/device/")
        XCTAssertEqual(NativeEndpoint.directoryPrefix(from: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/access/device/"))), "/access/device/")
        XCTAssertNil(NativeEndpoint.directoryPrefix(from: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/connect/?ticket=x"))))
        XCTAssertNil(NativeEndpoint.directoryPrefix(from: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/access/a%2Fb/index.html"))))
        XCTAssertNil(NativeEndpoint.directoryPrefix(from: try XCTUnwrap(URL(string:
            "https://desk.glkvm.cn/access/%2e%2e/device/"))))
        XCTAssertEqual(NativeEndpoint.sanitizeRoutePrefix("/"), "/")
        XCTAssertEqual(NativeEndpoint.sanitizeRoutePrefix("/access/device-1/"), "/access/device-1/")
        for bad in ["/access/../x/", "/access/a%2Fb/", "/access/a%5Cb/", "/access//x/",
                    "/connect/", "/access/x?y/", "/access/x#y/", "access/x/", "//"] {
            XCTAssertNil(NativeEndpoint.sanitizeRoutePrefix(bad), bad)
        }
        XCTAssertNil(endpoint.withRoutePrefix("/connect/"))
        let prefixed = try XCTUnwrap(endpoint.withRoutePrefix("/access/device/"))
        XCTAssertEqual(prefixed.refererString, "https://desk.glkvm.cn/access/device/")
        XCTAssertNil(prefixed.httpURL(path: "//evil.example/api"))
        XCTAssertNil(prefixed.websocketURL(path: "/api/ws?x=1", token: "t"))
    }

    func testBlockedCrossOriginOrDowngradeRedirectsAndRedirectLimitNeverPostLogin() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        for location in ["https://evil.example/x", "http://desk.glkvm.cn/x",
                         "https://user@desk.glkvm.cn/x", "https://desk.glkvm.cn:8443/x",
                         "//evil.example/x", "\\\\evil.example\\x", "https://desk.glkvm.cn\\@evil/x"] {
            let transport = FakeDeviceTransport { request in
                (Data(), try makeResponse(request, 302, headers: ["Location": location]))
            }
            let client = NativeKVMDClient(endpoint: endpoint, transport: transport)
            do {
                _ = try await client.login(password: "p")
                XCTFail("expected blocked redirect for \(location)")
            } catch let error as NativeSessionError {
                XCTAssertEqual(error, .relayUnavailable, location)
            }
            XCTAssertEqual(transport.requests.count, 1, location)
            XCTAssertTrue(transport.requests.allSatisfy { $0.httpMethod == "GET" }, location)
            client.close()
        }
        let loop = FakeDeviceTransport { request in
            (Data(), try makeResponse(request, 302, headers: ["Location": "/loop?leak=1"]))
        }
        let loopClient = NativeKVMDClient(endpoint: endpoint, transport: loop)
        do {
            _ = try await loopClient.login(password: "p")
            XCTFail("expected redirect limit")
        } catch let error as NativeSessionError {
            XCTAssertEqual(error, .relayUnavailable)
        }
        XCTAssertEqual(loop.requests.count, 1 + NativeRelayBootstrap.maxRedirects)
        XCTAssertTrue(loop.requests.allSatisfy { $0.httpMethod == "GET" })
        XCTAssertTrue(loop.requests.allSatisfy { !($0.url?.absoluteString.contains("cloud-secret") ?? false) })
        XCTAssertTrue(loop.requests.dropFirst().allSatisfy { $0.url?.query == "leak=1" })
        loopClient.close()
    }

    func testPreflightFailsClosedOnHTMLAndNeverPostsPassword() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        let html = Data("<html><body>gateway login</body></html>".utf8)
        let gateway = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            if url.path == "/remote" {
                return (Data(), try makeResponse(request, 302, headers: [
                    "Location": "/access/device/index.html"
                ]))
            }
            if url.path == "/access/device/index.html" {
                return (Data(), try makeResponse(request, 200))
            }
            if url.path == "/access/device/api/init/is_inited" {
                return (html, try makeResponse(request, 200))
            }
            XCTFail("unexpected request \(url.path)")
            return (html, try makeResponse(request, 500))
        }
        let gatewayClient = NativeKVMDClient(endpoint: endpoint, transport: gateway)
        do {
            _ = try await gatewayClient.login(password: "p")
            XCTFail("expected gateway failure")
        } catch let error as NativeSessionError {
            XCTAssertEqual(error, .relayUnavailable)
        }
        XCTAssertEqual(gateway.requests.count, 3)
        XCTAssertTrue(gateway.requests.allSatisfy { $0.httpMethod == "GET" })
        gatewayClient.close()

        let missing = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            if url.path == "/remote" {
                return (Data(), try makeResponse(request, 302, headers: [
                    "Location": "/access/device/"
                ]))
            }
            if url.path == "/access/device/" {
                return (Data(), try makeResponse(request, 200))
            }
            switch url.path {
            case "/access/device/api/init/is_inited", "/access/device/api/auth/check",
                 "/api/init/is_inited", "/api/auth/check":
                return (Data("not found".utf8), try makeResponse(request, 404))
            default:
                XCTFail("unexpected path \(url.path)")
                return (Data(), try makeResponse(request, 500))
            }
        }
        let missingClient = NativeKVMDClient(endpoint: endpoint, transport: missing)
        do {
            _ = try await missingClient.login(password: "p")
            XCTFail("expected route failure")
        } catch let error as NativeSessionError {
            XCTAssertEqual(error, .relayUnavailable)
        }
        XCTAssertEqual(missing.requests.count, 6)
        XCTAssertTrue(missing.requests.allSatisfy { $0.httpMethod == "GET" })
        XCTAssertTrue(missing.requests.allSatisfy { $0.httpBody == nil })
        missingClient.close()
    }

    func testPreflightAuthCheckFallbackAndRootFallbackSingleCredentialPost() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        let authCheck = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            switch url.path {
            case "/remote":
                return (Data(), try makeResponse(request, 302, headers: [
                    "Location": "/access/device/index.html",
                    "Set-Cookie": "route=r1; Path=/access/device; Secure"
                ]))
            case "/access/device/index.html":
                return (Data(), try makeResponse(request, 200))
            case "/access/device/api/init/is_inited":
                XCTAssertEqual(cookieValues(request), Set(["route=r1"]))
                return (Data(), try makeResponse(request, 404))
            case "/access/device/api/auth/check":
                XCTAssertEqual(cookieValues(request), Set(["route=r1"]))
                return (try jsonData(["ok": false, "result": ["error": "unauthorized"]]),
                        try makeResponse(request, 401))
            case "/access/device/api/auth/login":
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(cookieValues(request), Set(["route=r1"]))
                return (try jsonData(["ok": true, "result": ["token": "auth-check-token"]]),
                        try makeResponse(request, 200))
            default:
                XCTFail("unexpected path \(url.path)")
                return (Data(), try makeResponse(request, 500))
            }
        }
        let authClient = NativeKVMDClient(endpoint: endpoint, transport: authCheck)
        let token = try await authClient.login(password: "pw")
        XCTAssertEqual(token, "auth-check-token")
        XCTAssertEqual(authCheck.requests.filter { $0.httpMethod == "POST" }.count, 1)
        XCTAssertEqual(authCheck.requests.filter { $0.httpMethod == "POST" }.first?.url?.path,
                       "/access/device/api/auth/login")
        authClient.close()

        let rootFallback = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            switch url.path {
            case "/remote":
                return (Data(), try makeResponse(request, 302, headers: [
                    "Location": "/access/device/"
                ]))
            case "/access/device/":
                return (Data(), try makeResponse(request, 200))
            case "/access/device/api/init/is_inited", "/access/device/api/auth/check":
                return (Data(), try makeResponse(request, 404))
            case "/api/init/is_inited":
                XCTAssertEqual(request.httpMethod, "GET")
                return (try jsonData(["ok": true, "result": ["is_inited": true]]),
                        try makeResponse(request, 200))
            case "/api/auth/login":
                XCTAssertEqual(request.httpMethod, "POST")
                return (try jsonData(["ok": true, "result": ["token": "root-token"]]),
                        try makeResponse(request, 200))
            default:
                XCTFail("unexpected path \(url.path)")
                return (Data(), try makeResponse(request, 500))
            }
        }
        let rootClient = NativeKVMDClient(endpoint: endpoint, transport: rootFallback)
        let rootToken = try await rootClient.login(password: "pw")
        XCTAssertEqual(rootToken, "root-token")
        XCTAssertEqual(rootClient.endpoint.routePrefix, "/")
        XCTAssertEqual(rootFallback.requests.filter { $0.httpMethod == "POST" }.count, 1)
        rootClient.close()
    }

    func testRelayCancellationAndClosePreventFurtherRequests() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        let cancelled = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            if url.path == "/remote" { return (Data(), try makeResponse(request, 200)) }
            throw CancellationError()
        }
        let cancelledClient = NativeKVMDClient(endpoint: endpoint, transport: cancelled)
        do {
            _ = try await cancelledClient.login(password: "pw")
            XCTFail("expected cancellation")
        } catch let error as NativeSessionError {
            XCTAssertEqual(error, .cancelled)
        }
        XCTAssertEqual(cancelled.requests.count, 2)
        XCTAssertTrue(cancelled.requests.allSatisfy { $0.httpMethod == "GET" })
        cancelledClient.close()

        let unused = FakeDeviceTransport { request in
            XCTFail("no request expected after close")
            return (Data(), try makeResponse(request, 200))
        }
        let closedClient = NativeKVMDClient(endpoint: endpoint, transport: unused)
        closedClient.close()
        do {
            _ = try await closedClient.login(password: "pw")
            XCTFail("expected cancelled")
        } catch let error as NativeSessionError {
            XCTAssertEqual(error, .cancelled)
        }
        XCTAssertTrue(unused.requests.isEmpty)
    }

    func testBootstrapFailureAndHttpErrorsDoNotPostLoginOrRetry() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        let failing = FakeDeviceTransport { request in
            (Data("<html>gateway</html>".utf8), try makeResponse(request, 503))
        }
        let client = NativeKVMDClient(endpoint: endpoint, transport: failing)
        do {
            _ = try await client.login(password: "p")
            XCTFail("expected bootstrap failure")
        } catch let error as NativeSessionError {
            XCTAssertEqual(error, .relayUnavailable)
        }
        XCTAssertEqual(failing.requests.count, 1)
        XCTAssertEqual(failing.requests.first?.httpMethod, "GET")
        client.close()

        let network = FakeDeviceTransport { _ in throw URLError(.notConnectedToInternet) }
        let networkClient = NativeKVMDClient(endpoint: endpoint, transport: network)
        do {
            _ = try await networkClient.login(password: "p")
            XCTFail("expected network failure")
        } catch let error as NativeSessionError {
            XCTAssertEqual(error, .loginUnavailable)
        }
        XCTAssertEqual(network.requests.count, 1)
        networkClient.close()
    }

    func testLocalLoginSkipsBootstrapAndDoesNotSendRelayHeaders() async throws {
        let local = try XCTUnwrap(URL(string: "https://192.168.1.20:8443"))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: local, relay: nil))
        XCTAssertNil(endpoint.relayEntry)
        let transport = FakeDeviceTransport { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://192.168.1.20:8443/api/auth/login")
            XCTAssertNil(request.url?.query)
            XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            return (try jsonData(["ok": true, "result": ["token": "local-token"]]),
                    try makeResponse(request, 200))
        }
        let client = NativeKVMDClient(endpoint: endpoint, transport: transport)
        let token = try await client.login(password: "local-pass")
        XCTAssertEqual(token, "local-token")
        XCTAssertEqual(transport.requests.count, 1)
        client.close()
    }

    func testAuthTokenCookieFallbackAndSubsequentPropagation() async throws {
        let relay = try XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        var call = 0
        let transport = FakeDeviceTransport { request in
            call += 1
            switch call {
            case 1:
                return (Data(), try makeResponse(request, 200, headers: [
                    "Set-Cookie": "route=r1; Path=/; Secure"
                ]))
            case 2:
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.url?.path, "/api/init/is_inited")
                let cookies = cookieValues(request)
                XCTAssertEqual(cookies, Set(["route=r1"]))
                return (try jsonData(["ok": true, "result": ["is_inited": true]]), try makeResponse(request, 200))
            case 3:
                XCTAssertEqual(request.httpMethod, "POST")
                let cookies = cookieValues(request)
                XCTAssertEqual(cookies, Set(["route=r1"]))
                return (try jsonData(["ok": true, "result": [:]]), try makeResponse(request, 200, headers: [
                    "Set-Cookie": "auth_token=cookie-token; Path=/; HttpOnly"
                ]))
            case 4:
                XCTAssertEqual(request.value(forHTTPHeaderField: "token"), "cookie-token")
                let cookies = cookieValues(request)
                XCTAssertTrue(cookies.contains("route=r1"))
                XCTAssertTrue(cookies.contains("auth_token=cookie-token"))
                return (try jsonData(["ok": true, "result": ["uris": ["turn:x"]]]),
                        try makeResponse(request, 200))
            default:
                XCTFail("unexpected request")
                return (Data(), try makeResponse(request, 500))
            }
        }
        let client = NativeKVMDClient(endpoint: endpoint, transport: transport)
        let token = try await client.login(password: "pw")
        XCTAssertEqual(token, "cookie-token")
        let servers = await client.turnServers()
        XCTAssertEqual(servers.count, 1)
        XCTAssertEqual(transport.requests.count, 4)
        client.close()
    }

    func testLoginParserCategoriesCookieFallbackAndInvalidTokens() {
        let html = Data("<html><body>login page</body></html>".utf8)
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: html, statusCode: 200)),
                       "err:\(NativeSessionError.relayUnavailable)")
        XCTAssertEqual(NativeLoginParser.classify(data: html, statusCode: 200).category, .htmlRelay)
        XCTAssertEqual(NativeLoginParser.classify(data: Data(), statusCode: 302).category, .redirect)
        XCTAssertEqual(loginOutcome(NativeLoginParser.classify(data: Data(), statusCode: 302).result),
                       "err:\(NativeSessionError.relayUnavailable)")
        XCTAssertEqual(NativeLoginParser.classify(data: Data(), statusCode: 429).category, .rateLimited)
        XCTAssertEqual(loginOutcome(NativeLoginParser.classify(data: Data(), statusCode: 429).result),
                       "err:\(NativeSessionError.loginRateLimited)")
        XCTAssertEqual(NativeLoginParser.classify(data: Data(), statusCode: 500).category, .serverError)
        XCTAssertEqual(NativeLoginParser.classify(data: Data(), statusCode: 401).category,
                       .credentialsRejected)
        XCTAssertEqual(NativeLoginParser.classify(data: Data("not json".utf8), statusCode: 200).category,
                       .invalidJSON)

        let empty = try! jsonData(["ok": true, "result": [:]])
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: empty, statusCode: 200)),
                       "err:\(NativeSessionError.invalidResponse)")
        XCTAssertEqual(NativeLoginParser.classify(data: empty, statusCode: 200).category, .missingToken)
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(
            data: empty, statusCode: 200,
            setCookieHeaders: ["auth_token=cookie-token; Path=/; HttpOnly"])), "ok:cookie-token")
        XCTAssertEqual(NativeLoginParser.classify(
            data: empty, statusCode: 200,
            setCookieHeaders: ["auth_token=bad\ntoken; Path=/"]).category, .invalidToken)
        let loginURL = try! XCTUnwrap(URL(string: "https://desk.glkvm.cn/api/auth/login"))
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        for (header, expected) in [
            ("auth_token=expired-token; Path=/; Max-Age=0", "err:\(NativeSessionError.invalidResponse)"),
            ("auth_token=offdomain-token; Domain=evil.example; Path=/", "err:\(NativeSessionError.invalidResponse)"),
            ("auth_token=wrong-path-token; Path=/other", "err:\(NativeSessionError.invalidResponse)"),
            ("auth_token=good-token; Path=/; Secure", "ok:good-token")
        ] {
            let result = NativeLoginParser.parse(data: empty, statusCode: 200,
                                                 setCookieHeaders: [header], requestURL: loginURL, now: fixedNow)
            XCTAssertEqual(loginOutcome(result), expected, header)
        }

        let denied = try! jsonData(["ok": false, "result": ["token": "should-not-use"]])
        XCTAssertEqual(NativeLoginParser.classify(
            data: denied, statusCode: 200,
            setCookieHeaders: ["auth_token=cookie-token; Path=/"]).category, .credentialsRejected)
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(
            data: denied, statusCode: 200,
            setCookieHeaders: ["auth_token=cookie-token; Path=/"])), "err:\(NativeSessionError.loginRejected)")

        let twoStep = try! jsonData(["ok": true, "result": ["two_step_required": true]])
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(
            data: twoStep, statusCode: 200,
            setCookieHeaders: ["auth_token=cookie-token; Path=/"]))
                       , "err:\(NativeSessionError.twoFactorRequired)")

        for token in ["bad\ntoken", "bad token", "bad;token", "bad,token", "bad\u{7f}token"] {
            let body = try! jsonData(["ok": true, "result": ["token": token]])
            XCTAssertEqual(NativeLoginParser.classify(data: body, statusCode: 200).category,
                           .invalidToken, token)
            XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: body, statusCode: 200)),
                           "err:\(NativeSessionError.invalidResponse)", token)
        }
        let valid = try! jsonData(["ok": true, "result": ["token": "A-Z_a-z.0-9+="]])
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: valid, statusCode: 200)),
                       "ok:A-Z_a-z.0-9+=")

        let failedLogin = FakeDeviceTransport { request in
            if request.httpMethod == "GET" {
                if request.url?.path == "/api/init/is_inited" {
                    return (try jsonData(["ok": true, "result": ["is_inited": true]]),
                            try makeResponse(request, 200))
                }
                return (Data(), try makeResponse(request, 200))
            }
            return (try jsonData(["ok": false]), try makeResponse(request, 401))
        }
        let relay = try! XCTUnwrap(URL(string: relayEntryString))
        let endpoint = try! XCTUnwrap(NativeEndpoint.make(local: nil, relay: relay))
        let client = NativeKVMDClient(endpoint: endpoint, transport: failedLogin)
        let exp = expectation(description: "login rejected")
        Task {
            do {
                _ = try await client.login(password: "wrong")
                XCTFail("expected rejection")
            } catch let error as NativeSessionError {
                XCTAssertEqual(error, .loginRejected)
            } catch {
                XCTFail("unexpected error")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 3)
        XCTAssertEqual(failedLogin.requests.count, 3)
        XCTAssertEqual(failedLogin.requests.filter { $0.httpMethod == "POST" }.count, 1)
        client.close()
    }

    func testTransportPreferencePersistsWithoutIdentifiersAndPolicyBoundaries() {
        let name = "GLKVMTouch-TransportTests-\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .automatic)
        XCTAssertEqual(NativeTransportPreference.automatic.segmentIndex, 0)
        XCTAssertEqual(NativeTransportPreference.directH264.segmentIndex, 1)
        XCTAssertEqual(NativeTransportPreference.webRTC.segmentIndex, 2)
        XCTAssertEqual(NativeTransportPreference(segmentIndex: 1), .directH264)
        XCTAssertNil(NativeTransportPreference(segmentIndex: 9))
        NativeTransportPreference.webRTC.save(to: defaults)
        XCTAssertEqual(defaults.string(forKey: NativeTransportPreference.defaultsKey), "webRTC")
        XCTAssertFalse(NativeTransportPreference.defaultsKey.contains("token"))
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .webRTC)
        NativeTransportPreference.directH264.save(to: defaults)
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .directH264)
        defaults.set("unexpected", forKey: NativeTransportPreference.defaultsKey)
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .automatic)

        XCTAssertEqual(NativeTransportPolicy.initial(preference: .automatic), .directH264)
        XCTAssertEqual(NativeTransportPolicy.initial(preference: .directH264), .directH264)
        XCTAssertEqual(NativeTransportPolicy.initial(preference: .webRTC), .webRTC)
        for error in [NativeSessionError.directUnsupported, .directDecoderUnavailable,
                      .directConnection, .firstFrameTimeout, .signalingUnavailable] {
            XCTAssertEqual(NativeTransportPolicy.fallback(from: .directH264, preference: .automatic,
                                                          alreadyUsed: false, ready: false, error: error), .webRTC)
            XCTAssertNil(NativeTransportPolicy.fallback(from: .directH264, preference: .directH264,
                                                        alreadyUsed: false, ready: false, error: error))
            XCTAssertNil(NativeTransportPolicy.fallback(from: .directH264, preference: .automatic,
                                                        alreadyUsed: true, ready: false, error: error))
            XCTAssertNil(NativeTransportPolicy.fallback(from: .directH264, preference: .automatic,
                                                        alreadyUsed: false, ready: true, error: error))
            XCTAssertNil(NativeTransportPolicy.fallback(from: .webRTC, preference: .automatic,
                                                        alreadyUsed: false, ready: false, error: error))
        }
        XCTAssertNil(NativeTransportPolicy.fallback(from: .directH264, preference: .automatic,
                                                    alreadyUsed: false, ready: false, error: .loginRejected))
        XCTAssertNil(NativeTransportPolicy.fallback(from: .directH264, preference: .automatic,
                                                    alreadyUsed: false, ready: false, error: .loginUnavailable))
        XCTAssertEqual(NativeActiveTransport.directH264.label, "Direct H.264")
        XCTAssertEqual(NativeActiveTransport.webRTC.consoleLabel, "原生 WebRTC")
        XCTAssertEqual(NativeActiveTransport.directH264.consoleLabel, "原生 Direct H.264")
        XCTAssertEqual(NativeActiveTransport.directH264.consoleTransport, .directH264)
        XCTAssertEqual(NativeActiveTransport.webRTC.consoleTransport, .nativeWebRTC)
    }

    private func makeValidEdidForSettings() -> String {
        var block = [UInt8](repeating: 0, count: 128)
        block.replaceSubrange(0..<8, with: [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00])
        block[54] = 0x02
        block[55] = 0x3A
        block[56] = 0x80
        block[57] = 0x18
        block[58] = 0x70
        block[59] = 0x38
        block[60] = 0x20
        block[61] = 0x40
        let sum = block[0..<127].reduce(0) { ($0 + Int($1)) & 0xFF }
        block[127] = UInt8((256 - sum) & 0xFF)
        return block.map { String(format: "%02x", $0) }.joined()
    }

    func testPrivacyReadbackAndRestorePolicyPreservation() async throws {
        let local = try XCTUnwrap(URL(string: "https://192.168.1.20:8443"))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: local, relay: nil))
        var privacy = false
        var mismatch = false
        let transport = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            if url.path == "/api/auth/login" {
                return (try jsonData(["ok": true, "result": ["token": "settings-token"]]), try makeResponse(request, 200))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "token"), "settings-token")
            if request.httpMethod == "POST" {
                XCTAssertEqual(url.path, "/api/system/set_param")
                XCTAssertNil(request.httpBody)
                XCTAssertTrue(["privacy_enable=true", "privacy_enable=false"].contains(url.query ?? ""))
                privacy = url.query == "privacy_enable=true"
            } else {
                XCTAssertEqual(url.path, "/api/system/get_param")
                XCTAssertNil(url.query)
            }
            let value = mismatch && request.httpMethod == "GET" ? !privacy : privacy
            return (try jsonData(["ok": true, "result": ["success": true, "privacy_enable": value,
                                                        "privacy_restore": true]]), try makeResponse(request, 200))
        }
        let client = NativeKVMDClient(endpoint: endpoint, transport: transport)
        _ = try await client.login(password: "pw")
        let initial = await client.loadScreenPrivacy()
        XCTAssertFalse(try initial.get())
        let enabled = await client.applyScreenPrivacy(true)
        XCTAssertTrue(try enabled.get())
        let disabled = await client.applyScreenPrivacy(false)
        XCTAssertFalse(try disabled.get())
        mismatch = true
        let rejected = await client.applyScreenPrivacy(true)
        XCTAssertEqual(rejected, .failure(.notApplied))
        for json in [#"{"ok":false}"#, #"{"result":{"success":true}}"#,
                     #"{"success":true,"privacy_enable":1}"#, #"{"success":false,"privacy_enable":true}"#] {
            XCTAssertThrowsError(try NativeVideoSettingsParser.parsePrivacy(data: Data(json.utf8), statusCode: 200))
        }
    }

    func testNativeSessionSettingsAPIReusesAuthenticatedSameOriginRoutingAndVerifiesApply() async throws {
        let local = try XCTUnwrap(URL(string: "https://192.168.1.20:8443"))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: local, relay: nil))
        let edid = makeValidEdidForSettings()
        var streamerApplied = false
        var edidApplied = ""
        var listMissing = false
        var rejectSetParams = false
        let streamerData: (Int, Bool) -> Data = { fps, zeroDelay in
            let features: [String: Any] = ["resolution": true, "h264": true,
                                           "zero_delay": true, "venc_mode": true]
            let limits: [String: Any] = [
                "available_resolutions": ["1920x1080", "1280x720"],
                "desired_fps": ["min": 10, "max": 60],
                "h264_bitrate": ["min": 500, "max": 8000]
            ]
            let params: [String: Any] = [
                "resolution": "1920x1080", "desired_fps": fps, "h264_bitrate": 2000,
                "zero_delay": zeroDelay, "venc_mode": "normal"
            ]
            return try! jsonData(["ok": true, "result": [
                "features": features, "limits": limits, "params": params
            ]])
        }
        let transport = FakeDeviceTransport { request in
            let url = try XCTUnwrap(request.url)
            let path = url.path
            if request.httpMethod == "POST" && path == "/api/auth/login" {
                return (try jsonData(["ok": true, "result": ["token": "settings-token"]]),
                        try makeResponse(request, 200))
            }
            XCTAssertEqual(url.host, "192.168.1.20")
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(request.value(forHTTPHeaderField: "token"), "settings-token")
            XCTAssertTrue(cookieValues(request).contains("auth_token=settings-token"))
            switch (request.httpMethod, path) {
            case ("GET", "/api/streamer"):
                return (streamerData(streamerApplied ? 60 : 30, streamerApplied),
                        try makeResponse(request, 200))
            case ("POST", "/api/streamer/set_params"):
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let dict = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
                XCTAssertNil(request.httpBody)
                if rejectSetParams {
                    XCTAssertEqual(dict, ["desired_fps": "45"])
                    return (try jsonData(["ok": false]), try makeResponse(request, 200))
                }
                XCTAssertEqual(dict, ["desired_fps": "60", "zero_delay": "true"])
                streamerApplied = true
                return (try jsonData(["ok": true, "result": [:]]), try makeResponse(request, 200))
            case ("GET", "/api/upgrade/get_edid"):
                return (try jsonData(["ok": true, "result": ["edid": edidApplied]]),
                        try makeResponse(request, 200))
            case ("GET", "/api/upgrade/version"):
                if listMissing { return (Data(), try makeResponse(request, 404)) }
                return (try jsonData(["ok": true, "result": ["model": "rm10"]]),
                        try makeResponse(request, 200))
            case ("GET", "/api/upgrade/edid_list"):
                if listMissing { return (Data(), try makeResponse(request, 404)) }
                let list: [[String: Any]] = [["name": "Office FHD", "edid": edid]]
                return (try jsonData(list), try makeResponse(request, 200))
            case ("POST", "/api/upgrade/edid"):
                XCTAssertNil(url.query)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"),
                               "application/x-www-form-urlencoded")
                let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                XCTAssertEqual(body, "edid=\(edid.uppercased())")
                XCTAssertFalse(body.contains("{"))
                XCTAssertFalse(body.contains("\""))
                edidApplied = edid.uppercased()
                return (try jsonData(["ok": true, "result": ["status": "success"]]),
                        try makeResponse(request, 200))
            default:
                XCTFail("unexpected request \(request.httpMethod ?? "?") \(path)")
                return (Data(), try makeResponse(request, 500))
            }
        }
        let client = NativeKVMDClient(endpoint: endpoint, transport: transport)
        _ = try await client.login(password: "pw")

        let loaded = await client.loadStreamerSettings()
        guard case .success(let state) = loaded else {
            XCTFail("streamer load failed: \(loaded)")
            return
        }
        var draft = NativeVideoSettingsDraft.from(state)
        draft.desiredFPS = 60
        draft.zeroDelay = true
        let query = try NativeVideoSettingsAPI.query(draft: draft, state: state)
        XCTAssertEqual(NativeVideoSettingsAPI.fieldNames(in: query), Set(["desired_fps", "zero_delay"]))
        let applied = await client.applyStreamerSettings(query: query, draft: draft)
        guard case .success(let updated) = applied else {
            XCTFail("streamer apply failed: \(applied)")
            return
        }
        XCTAssertEqual(updated.params.desiredFPS, 60)
        XCTAssertEqual(updated.params.zeroDelay, true)
        XCTAssertEqual(updated.params.h264Bitrate, 2000)

        var rejectedDraft = NativeVideoSettingsDraft.from(updated)
        rejectedDraft.desiredFPS = 45
        let rejectedQuery = try NativeVideoSettingsAPI.query(draft: rejectedDraft, state: updated)
        rejectSetParams = true
        let rejected = await client.applyStreamerSettings(query: rejectedQuery, draft: rejectedDraft)
        rejectSetParams = false
        if case .failure(.rejected) = rejected {
        } else {
            XCTFail("expected rejection, got \(rejected)")
        }

        let edidLoad = await client.loadEdidSettings()
        guard case .success(let load) = edidLoad else {
            XCTFail("edid load failed: \(edidLoad)")
            return
        }
        XCTAssertEqual(load.current, "")
        XCTAssertEqual(load.model, "rm10")
        XCTAssertEqual(load.presets?.count, 1)
        XCTAssertEqual(load.presets?.first?.displayTitle, "Office FHD（1920×1080）")
        XCTAssertNil(load.presetsError)

        let edidApply = await client.applyEdidPreset(normalized: edid)
        guard case .success(let readback) = edidApply else {
            XCTFail("edid apply failed: \(edidApply)")
            return
        }
        XCTAssertEqual(NativeEdidTools.normalize(readback), edid.uppercased())

        let edidAgain = await client.loadEdidSettings()
        guard case .success(let matched) = edidAgain else {
            XCTFail("edid reload failed: \(edidAgain)")
            return
        }
        XCTAssertEqual(matched.current, edid.uppercased())
        XCTAssertEqual(NativeVideoSettingsParser.matchingPreset(
            currentEDID: matched.current, presets: matched.presets ?? [])?.name, "Office FHD")

        let beforeValidation = transport.requests.count
        let badQuery = await client.applyStreamerSettings(
            query: [URLQueryItem(name: "video_format", value: "1")],
            draft: NativeVideoSettingsDraft(resolution: nil, desiredFPS: nil,
                                            h264Bitrate: nil, vencMode: nil, zeroDelay: nil))
        if case .failure(.validation) = badQuery {
        } else {
            XCTFail("expected validation failure, got \(badQuery)")
        }
        let badEdid = await client.applyEdidPreset(normalized: "not-an-edid")
        if case .failure(.validation) = badEdid {
        } else {
            XCTFail("expected validation failure, got \(badEdid)")
        }
        XCTAssertEqual(transport.requests.count, beforeValidation)

        listMissing = true
        let missingList = await client.loadEdidSettings()
        guard case .success(let missingLoad) = missingList else {
            XCTFail("expected current EDID with list error: \(missingList)")
            return
        }
        XCTAssertNil(missingLoad.presets)
        XCTAssertNil(missingLoad.model)
        XCTAssertEqual(missingLoad.presetsError, .unavailable)
        listMissing = false

        client.close()
        let stale = await client.loadStreamerSettings()
        if case .failure(.stale) = stale {
        } else {
            XCTFail("expected stale failure, got \(stale)")
        }
    }
}
