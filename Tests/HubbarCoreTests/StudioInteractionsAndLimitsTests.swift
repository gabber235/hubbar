import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

@MainActor
struct StudioInteractionsAndLimitsTests {
    let now = date("2026-12-06T00:30:00Z")

    // MARK: 1. CanvasViewport zoom & drag math

    @Test func nodeDragDeltaTracksMouseOneToOneAtEveryZoomLevel() {
        for zoom in [0.35, 0.68, 1.0, 1.5] as [CGFloat] {
            let viewport = CanvasViewport(pan: CGSize(width: 45, height: -20), zoom: zoom)
            let startWorld = CanvasPoint(x: 200, y: 120)
            let screenDelta = CGSize(width: 84, height: -52)

            let startScreen = viewport.screenPoint(for: startWorld)
            let worldDelta = viewport.worldDelta(forScreenDelta: screenDelta)
            let endWorld = CanvasPoint(x: startWorld.x + worldDelta.x, y: startWorld.y + worldDelta.y)
            let endScreen = viewport.screenPoint(for: endWorld)

            #expect(abs((endScreen.x - startScreen.x) - screenDelta.width) < 1e-6)
            #expect(abs((endScreen.y - startScreen.y) - screenDelta.height) < 1e-6)
        }
    }

    @Test func zoomingAroundViewportCenterOrPointerKeepsAnchorFixed() {
        let initial = CanvasViewport(pan: CGSize(width: 120, height: 80), zoom: 0.8)
        let center = CGPoint(x: 450, y: 380)
        let worldAtCenterBefore = initial.worldPoint(for: center)

        let zoomedOut = initial.zoomed(to: 0.5, around: center)
        let screenAfterOut = zoomedOut.screenPoint(for: worldAtCenterBefore)
        #expect(abs(screenAfterOut.x - center.x) < 1e-5)
        #expect(abs(screenAfterOut.y - center.y) < 1e-5)

        let pointer = CGPoint(x: 610, y: 210)
        let worldAtPointerBefore = zoomedOut.worldPoint(for: pointer)
        let zoomedIn = zoomedOut.zoomed(by: CanvasViewport.scrollZoomFactor(deltaY: 3, precise: false), around: pointer)
        let screenAfterIn = zoomedIn.screenPoint(for: worldAtPointerBefore)
        #expect(abs(screenAfterIn.x - pointer.x) < 1e-5)
        #expect(abs(screenAfterIn.y - pointer.y) < 1e-5)
        #expect(zoomedIn.zoom > zoomedOut.zoom)
    }

    @Test func fitCentersBoundsInsideViewport() {
        let bounds = CGRect(x: 60, y: 60, width: 1200, height: 600)
        let viewportSize = CGSize(width: 900, height: 700)
        let fitted = CanvasViewport.fit(bounds: bounds, in: viewportSize)
        let topLeft = fitted.screenPoint(for: CanvasPoint(x: bounds.minX, y: bounds.minY))
        let bottomRight = fitted.screenPoint(for: CanvasPoint(x: bounds.maxX, y: bounds.maxY))
        let midX = (topLeft.x + bottomRight.x) / 2
        let midY = (topLeft.y + bottomRight.y) / 2
        #expect(abs(midX - viewportSize.width / 2) < 1)
        #expect(abs(midY - viewportSize.height / 2) < 1)
    }

    // MARK: 2. Studio live block drag-and-drop across columns and within a column

    @Test func studioBlockDragMovesAcrossColumnsIntoEmptyColumnAndReordersWithinColumn() throws {
        var layout = Layout.standard
        let col1ID = try #require(layout.items.first?.columns.first?.id)
        let col2Optional = layout.addColumn(to: "main", title: "Providers", width: 320)
        let col2ID = try #require(col2Optional)
        let col1 = SurfaceTarget.column(itemID: "main", columnID: col1ID)
        let col2 = SurfaceTarget.column(itemID: "main", columnID: col2ID)

        // Move "menu-pools" from column 1 into empty column 2 via drag hit-testing.
        var drag = try #require(StudioBlockDrag(existingBlockID: "menu-pools", in: layout, start: CGPoint(x: 100, y: 300), frame: CGRect(x: 20, y: 260, width: 280, height: 80)))
        let targetFrames: [SurfaceTarget: CGRect] = [
            col1: CGRect(x: 20, y: 40, width: 300, height: 420),
            col2: CGRect(x: 340, y: 40, width: 300, height: 120),
        ]
        let blockFrames: [String: CGRect] = [
            "menu-outlook": CGRect(x: 30, y: 50, width: 280, height: 80),
            "menu-pace": CGRect(x: 30, y: 140, width: 135, height: 70),
            "menu-per-day": CGRect(x: 175, y: 140, width: 135, height: 70),
            "menu-days": CGRect(x: 30, y: 220, width: 280, height: 70),
            "menu-accounts": CGRect(x: 30, y: 360, width: 280, height: 80),
        ]

        let dropInCol2 = StudioBlockDrag.resolveDropTarget(
            for: drag,
            at: CGPoint(x: 420, y: 90),
            in: layout,
            targetFrames: targetFrames,
            blockFrames: blockFrames
        )
        #expect(dropInCol2 == StudioBlockDrag.DropTarget(target: col2, index: 0))
        drag.dropTarget = dropInCol2
        layout = drag.apply(to: layout)
        #expect(layout[col2].map(\.id) == ["menu-pools"])
        #expect(!layout[col1].contains(where: { $0.id == "menu-pools" }))

        // Reorder "menu-accounts" to the top of column 1.
        var reorderDrag = try #require(StudioBlockDrag(existingBlockID: "menu-accounts", in: layout, start: CGPoint(x: 100, y: 380), frame: CGRect(x: 30, y: 360, width: 280, height: 80)))
        let topDrop = StudioBlockDrag.resolveDropTarget(
            for: reorderDrag,
            at: CGPoint(x: 100, y: 60),
            in: layout,
            targetFrames: targetFrames,
            blockFrames: blockFrames
        )
        #expect(topDrop == StudioBlockDrag.DropTarget(target: col1, index: 0))
        reorderDrag.dropTarget = topDrop
        layout = reorderDrag.apply(to: layout)
        #expect(layout[col1].first?.id == "menu-accounts")

        // Drag a new block from the palette into column 2.
        var paletteDrag = StudioBlockDrag(paletteKind: .used, start: CGPoint(x: 900, y: 200), frame: CGRect(x: 840, y: 180, width: 140, height: 64))
        paletteDrag.dropTarget = StudioBlockDrag.DropTarget(target: col2, index: 1)
        layout = paletteDrag.apply(to: layout)
        #expect(layout[col2].count == 2)
        #expect(layout[col2].last?.kind == .used)
    }

    // MARK: 3. Graph-aware Auto-Arrange centers shorter layers & aligns connected sources

    @Test func autoArrangeCentersConnectedNodesInsteadOfTopAligning() {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 1, recentRequests: [], sourceID: "hub")
        let b = Account(id: AccountID(rawValue: "b"), provider: .claude, label: "b@example.com", status: .active, requestsServed: 0, recentRequests: [], sourceID: "hub")
        let agy = Account(id: AccountID(rawValue: "antigravity:gemini"), provider: .antigravity, label: "Gemini", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")
        let pools = Pool.resolve([
            Config.Pool(id: "p1", name: "Primary", accounts: ["a"]),
            Config.Pool(id: "p2", name: "Overflow", accounts: ["b"]),
            Config.Pool(id: "p3", name: "Gemini", accounts: ["antigravity:gemini"]),
        ], accounts: [a, b, agy])
        let sources: [SourceConfig] = [
            .cliProxy(id: "hub", url: URL(string: "https://hub.example.net")!),
            .antigravity(id: "antigravity"),
        ]
        var layout = Layout.standard
        _ = layout.addColumn(to: "main", title: "Second", width: 320)
        let content = MenuContent(
            connection: .live,
            accounts: [a, b, agy],
            busy: a.id,
            quotas: [:],
            now: now,
            pools: pools,
            layout: layout,
            sources: sources
        )
        let wires = StudioGraph.wires(layout: layout, content: content)
        let nodeSizes: [String: CGSize] = [
            "source:hub": CGSize(width: 244, height: 100),
            "source:antigravity": CGSize(width: 244, height: 100),
            "pool:p1": CGSize(width: 244, height: 96),
            "pool:p2": CGSize(width: 244, height: 96),
            "pool:p3": CGSize(width: 244, height: 96),
            "item:main": CGSize(width: 680, height: 700),
            "hover:pool-default": CGSize(width: 328, height: 340),
        ]

        let arranged = StudioGraph.arrangedPositions(
            sources: sources,
            pools: pools,
            items: layout.items,
            hoverPanels: layout.hoverPanels,
            wires: wires,
            nodeSizes: nodeSizes
        )

        let itemPos = arranged.positions["item:main"]!
        let hoverPos = arranged.positions["hover:pool-default"]!
        let hubPos = arranged.positions["source:hub"]!
        let agyPos = arranged.positions["source:antigravity"]!

        // Hover panel sits right of the wide 2-column Menu Bar Item without overlapping, and vertically centered against it.
        #expect(hoverPos.x > itemPos.x + 680)
        let itemMidY = itemPos.y + 350
        let hoverMidY = hoverPos.y + 170
        #expect(abs(hoverMidY - itemMidY) < 40)

        // Sources are centered near the pools they feed instead of pinned to y=60.
        #expect(hubPos.y > 100)
        #expect(agyPos.y > hubPos.y)
    }

    // MARK: 4. Multi-window quota targeting (5h, weekly, tightest, all)

    @Test func windowSelectionResolvesFiveHourWeeklyTightestAndAllLimits() {
        let a = Account(id: AccountID(rawValue: "agy:gemini"), provider: .antigravity, label: "Gemini Models", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")
        let pool = Pool(id: "gemini", name: "Gemini", accounts: [a.id])
        let content = MenuContent(
            connection: .live,
            accounts: [a],
            busy: a.id,
            quotas: [
                a.id: [
                    QuotaWindow(length: .fiveHours, usedPercent: 45, resetsAt: now.addingTimeInterval(3 * 3600)),
                    QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: now.addingTimeInterval(5 * 86_400)),
                ],
            ],
            now: now,
            pools: [pool],
            locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!
        )

        #expect(content.windows(for: pool, selection: .all).map(\.length) == [.fiveHours, .weekly])
        #expect(content.used(pool, window: .weekly) == 12)
        #expect(content.used(pool, window: .short) == 45)
        #expect(content.used(pool, window: .tightest) == 45)

        // Used / Left blocks respect window selection and render cleanly for both single and multi-window modes.
        let leftAll = Block(kind: .used, subject: .pool("gemini"), width: .wide, options: ["count": "down", "window": "all"])
        let leftShort = Block(kind: .used, subject: .pool("gemini"), width: .regular, options: ["count": "down", "window": "short"])
        let readingShort = UsedBlock.reading(pool, content, down: true, window: .short)
        #expect(readingShort?.title == "5h left")
        #expect(readingShort?.value == "55%")

        let poolsAll = Block(kind: .pools, width: .wide, options: ["answer": "left", "window": "all"])
        #expect(PoolsBlock.answer(pool, content, "left", window: .all) == "5h 55% · 7d 88%")

        let multiSize = render(BlockStack(blocks: [leftAll, leftShort, poolsAll], content: content), size: CGSize(width: 320, height: 500))
        #expect(multiSize.width > 0 && multiSize.height > 100)

        let barAll = Block(kind: .used, subject: .pool("gemini"), width: .regular, options: ["count": "down", "window": "all"])
        let barSize = render(MenuBarStrip(blocks: [barAll], content: content), size: CGSize(width: 240, height: 24))
        #expect(barSize.width > 0 && barSize.height > 0)
    }

    // MARK: 5. Persistent pool and account reordering

    @Test func poolAndAccountCustomOrderingPersistsAndPreservesUnlistedItems() throws {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 50, recentRequests: [5], sourceID: "hub")
        let b = Account(id: AccountID(rawValue: "b"), provider: .claude, label: "b@example.com", status: .active, requestsServed: 10, recentRequests: [1], sourceID: "hub")
        let c = Account(id: AccountID(rawValue: "c"), provider: .antigravity, label: "Gemini", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")

        var agg = SourceAggregator()
        agg.observe(SourceSnapshot(sourceID: "hub", observedAt: now, accounts: [a, b], quotas: [:], plans: [:], activeAccounts: [a.id]))
        agg.observe(SourceSnapshot(sourceID: "antigravity", observedAt: now, accounts: [c], quotas: [:], plans: [:], activeAccounts: []))

        #expect(agg.orderedAccounts.map(\.id) == [a.id, b.id, c.id])
        #expect(agg.orderedAccounts(customOrder: ["c", "b"]).map(\.id) == [c.id, b.id, a.id])

        let pools = Pool.resolve(
            [Config.Pool(id: "main", name: "Main", accounts: ["a"])],
            accounts: [a, b, c],
            order: ["c", "main"]
        )
        #expect(pools.map(\.id) == ["c", "main", "b"])

        let config = Config(poolOrder: ["c", "main"], accountOrder: ["c", "b", "a"])
        let decoded = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
        #expect(decoded.poolOrder == ["c", "main"])
        #expect(decoded.accountOrder == ["c", "b", "a"])
    }

    // MARK: 6. Popover scrolling caps tall MenuView height while keeping short menus compact

    @Test func menuViewCapsHeightWhenTallAndStaysNaturalWhenShort() {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 10, recentRequests: [], sourceID: "hub")
        let pools = (1 ... 12).map { i in Pool(id: "p\(i)", name: "Pool \(i)", accounts: [a.id]) }
        let tallLayout = Layout(
            menuBar: [Block(kind: .name)],
            menu: [
                Block(kind: .outlook, width: .wide),
                Block(kind: .used, width: .wide),
                Block(kind: .pools, width: .wide),
                Block(kind: .accounts, width: .wide),
            ],
            hover: []
        )
        let content = MenuContent(
            connection: .live,
            accounts: [a],
            busy: a.id,
            quotas: [a.id: [QuotaWindow(length: .weekly, usedPercent: 40, resetsAt: now.addingTimeInterval(3 * 86_400))]],
            now: now,
            pools: pools,
            layout: tallLayout
        )

        let uncapped = render(MenuView(content: content), size: CGSize(width: 340, height: 1400))
        let capped = render(MenuView(content: content, maxHeight: 360), size: CGSize(width: 340, height: 1400))
        #expect(uncapped.height > 420)
        #expect(capped.height <= 365)

        let shortLayout = Layout(menuBar: [], menu: [Block(kind: .name, width: .wide)], hover: [])
        let shortContent = content.with(shortLayout)
        let shortCapped = render(MenuView(content: shortContent, maxHeight: 600), size: CGSize(width: 340, height: 800))
        #expect(shortCapped.height < 260)
    }

    // MARK: 7. Anthropic credit key validation & upstream JSON error extraction

    @Test func anthropicRejectsStandardAPIKeyAndParsesUpstreamErrorJSON() async throws {
        let problem = CreditClient.anthropicKeyProblem("sk-ant-api03-example")
        #expect(problem != nil)
        #expect(problem?.contains("sk-ant-admin") == true)
        #expect(CreditClient.anthropicKeyProblem("sk-ant-admin01-example") == nil)

        let source = SourceConfig(id: "anth", kind: .cloudCredits, name: "Anthropic", options: ["provider": "anthropic"])
        let client = CreditClient(source: source, apiKey: "sk-ant-api03-example")
        do {
            _ = try await client.fetch(now: now)
            Issue.record("Expected standard Anthropic key to fail with actionable message")
        } catch let HubError.provider(status, message) {
            #expect(status == 401)
            #expect(message.contains("Admin API key"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let errBody = Data(#"{"type":"error","error":{"type":"authentication_error","message":"The Admin API requires an Admin API key."}}"#.utf8)
        #expect(CreditClient.parseErrorMessage(from: errBody) == "The Admin API requires an Admin API key.")
        #expect(CreditClient.parseErrorMessage(from: Data(#"{"message":"Quota exceeded"}"#.utf8)) == "Quota exceeded")
        #expect(CreditClient.parseErrorMessage(from: Data()) == nil)
        #expect(CreditClient.parseErrorMessage(from: Data("not-json".utf8)) == nil)

        // Token-type Anthropic cost lines aggregate cleanly under their model name.
        let tokenReport = Data("""
        {
          "data": [
            {
              "starting_at": "2026-12-05T00:00:00Z",
              "results": [
                {"amount": "646.1155", "description": "Claude Opus 5.5 - Input Tokens, Cache Write", "model": "claude-opus-5-5"},
                {"amount": "80.294", "description": "Claude Opus 5.5 - Output Tokens", "model": "claude-opus-5-5"},
                {"amount": "150.0", "description": "Claude Haiku 5.5 - Input Tokens", "model": "claude-haiku-5-5"}
              ]
            }
          ]
        }
        """.utf8)
        let adminClient = CreditClient(source: source, apiKey: "sk-ant-admin01-test")
        let snap = try adminClient.decodeAnthropicCostReport(tokenReport, now: now)
        #expect(snap.breakdown.map(\.label) == ["Claude Opus 5.5", "Claude Haiku 5.5"])
        #expect(abs((snap.breakdown.first?.dollars ?? 0) - 7.264095) < 1e-4)
    }

    // MARK: 8. Canvas input router (middle mouse pan & Ctrl/Cmd+scroll zoom)

    @Test func canvasInputRouterRoutesMiddleMousePanAndModifierScrollZoom() {
        var router = CanvasInputRouter()
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)

        // Non-middle buttons and clicks outside bounds pass through.
        #expect(router.handleMiddleMouseDown(buttonNumber: 0, at: CGPoint(x: 100, y: 100), in: bounds) == .passthrough)
        #expect(router.handleMiddleMouseDown(buttonNumber: 2, at: CGPoint(x: 900, y: 100), in: bounds) == .passthrough)
        #expect(router.handleMiddleMouseDragged(to: CGPoint(x: 120, y: 130)) == .passthrough)
        #expect(router.handleMiddleMouseUp() == .passthrough)

        // Middle mouse drag pans regardless of what is underneath and tracks deltas cleanly.
        #expect(router.handleMiddleMouseDown(buttonNumber: 2, at: CGPoint(x: 100, y: 100), in: bounds) == .consume)
        #expect(router.isMiddleDragging)
        #expect(router.handleMiddleMouseDragged(to: CGPoint(x: 145, y: 80)) == .pan(CGSize(width: 45, height: -20)))
        #expect(router.handleMiddleMouseUp() == .consume)
        #expect(!router.isMiddleDragging)

        // Cancel stops an in-flight drag.
        _ = router.handleMiddleMouseDown(buttonNumber: 2, at: CGPoint(x: 10, y: 10), in: bounds)
        router.cancel()
        #expect(!router.isMiddleDragging)

        // Scroll outside canvas passes through (so right inspector still scrolls).
        #expect(router.handleScroll(deltaX: 0, deltaY: -10, precise: true, zoomModifierHeld: false, at: CGPoint(x: 850, y: 200), in: bounds) == .passthrough)

        // Ctrl/Cmd + scroll zooms anchored at the pointer.
        let pointer = CGPoint(x: 320, y: 240)
        let zoomAction = router.handleScroll(deltaX: 0, deltaY: 20, precise: true, zoomModifierHeld: true, at: pointer, in: bounds)
        if case let .zoom(factor, anchor) = zoomAction {
            #expect(factor > 1.0)
            #expect(anchor == pointer)
        } else {
            Issue.record("Expected zoom action, got \(zoomAction)")
        }
        #expect(router.handleScroll(deltaX: 0, deltaY: 0, precise: true, zoomModifierHeld: true, at: pointer, in: bounds) == .consume)

        // Plain scroll pans (precise 1x, discrete 12x).
        #expect(router.handleScroll(deltaX: 10, deltaY: -5, precise: true, zoomModifierHeld: false, at: pointer, in: bounds) == .pan(CGSize(width: 10, height: -5)))
        #expect(router.handleScroll(deltaX: 1, deltaY: -2, precise: false, zoomModifierHeld: false, at: pointer, in: bounds) == .pan(CGSize(width: 12, height: -24)))
        #expect(router.handleScroll(deltaX: 0, deltaY: 0, precise: true, zoomModifierHeld: false, at: pointer, in: bounds) == .consume)
    }

    // MARK: 9. WindowLength labels, multi-window blocks, and studio inspectors with reordering

    @Test func windowLengthLabelsAndMultiWindowBlocksRenderAcrossLooksAndSurfaces() {
        #expect(WindowLength.fiveHours.label == "5-hour")
        #expect(WindowLength.fiveHours.shortLabel == "5h")
        #expect(WindowLength.weekly.label == "Weekly")
        #expect(WindowLength.weekly.shortLabel == "7d")
        #expect(WindowLength.other(seconds: 30 * 86_400).label == "Monthly")
        #expect(WindowLength.other(seconds: 30 * 86_400).shortLabel == "30d")
        #expect(WindowLength.other(seconds: 86_400).label == "Daily")
        #expect(WindowLength.other(seconds: 86_400).shortLabel == "1d")
        #expect(WindowLength.other(seconds: 3 * 86_400).label == "3-day")
        #expect(WindowLength.other(seconds: 2 * 3600).label == "2-hour")
        #expect(WindowLength.other(seconds: 2 * 3600).shortLabel == "2h")
        #expect(WindowLength.other(seconds: 1800).label == "30m")
        #expect(WindowLength.other(seconds: 1800).shortLabel == "30m")

        for sel in WindowSelection.allCases {
            #expect(!sel.label.isEmpty)
        }

        let quotaWindows = [
            QuotaWindow(length: .fiveHours, usedPercent: 85, resetsAt: now.addingTimeInterval(2 * 3600)),
            QuotaWindow(length: .weekly, usedPercent: 25, resetsAt: now.addingTimeInterval(5 * 86_400)),
        ]
        #expect(WindowSelection.primary.resolve(from: quotaWindows).map(\.length) == [.weekly])
        #expect(WindowSelection.weekly.resolve(from: quotaWindows).map(\.length) == [.weekly])
        #expect(WindowSelection.short.resolve(from: quotaWindows).map(\.length) == [.fiveHours])
        #expect(WindowSelection.tightest.resolve(from: quotaWindows).map(\.length) == [.fiveHours])
        #expect(WindowSelection.all.resolve(from: quotaWindows).map(\.length) == [.fiveHours, .weekly])
        #expect(WindowSelection.all.resolve(from: [] as [QuotaWindow]).isEmpty)
        #expect(WindowSelection.all.resolve(from: [] as [PoolWindow]).isEmpty)

        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 20, recentRequests: [2], sourceID: "hub")
        let b = Account(id: AccountID(rawValue: "b"), provider: .antigravity, label: "Gemini Models", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")
        let pools = Pool.resolve([
            Config.Pool(id: "p1", name: "Primary", accounts: ["a"]),
            Config.Pool(id: "p2", name: "Gemini", accounts: ["b"]),
        ], accounts: [a, b])
        let content = MenuContent(
            connection: .live,
            accounts: [a, b],
            busy: a.id,
            quotas: [a.id: quotaWindows, b.id: quotaWindows],
            plans: [a.id: "Max 20x", b.id: "Antigravity"],
            now: now,
            pools: pools,
            sources: [
                .cliProxy(id: "hub", name: "Hub", url: URL(string: "https://hub.example.net")!),
                SourceConfig(id: "anth", kind: .cloudCredits, name: "Anthropic", options: ["provider": "anthropic"]),
                SourceConfig(id: "oai", kind: .cloudCredits, name: "OpenAI", options: ["provider": "openai"]),
                SourceConfig(id: "or", kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"]),
            ],
            locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!
        )

        #expect(content.windowProgress(pools[0], window: .short) != nil)
        #expect(content.windowLength(pools[0], window: .short) == 18_000)
        #expect(content.resetsAt(pools[0], window: .short) != nil)
        #expect(content.perDay(pools[0], window: .weekly) != nil)

        // Render Used, Reset, Pools, Accounts, and MenuBarItem across multi-window & single-window looks.
        let menuBlocks: [Block] = [
            Block(kind: .used, subject: .pool("p1"), width: .wide, options: ["window": "all", "look": "bar"]),
            Block(kind: .used, subject: .pool("p1"), width: .regular, options: ["window": "all", "look": "ring", "count": "down"]),
            Block(kind: .used, subject: .pool("p1"), width: .regular, options: ["window": "short", "look": "battery"]),
            Block(kind: .used, subject: .pool("p1"), width: .regular, options: ["window": "tightest", "look": "cells"]),
            Block(kind: .used, subject: .pool("p1"), width: .wide, options: ["window": "weekly", "look": "againstTime"]),
            Block(kind: .used, subject: .pool("p1"), width: .compact, options: ["window": "all"]),
            Block(kind: .reset, subject: .pool("p1"), width: .wide, options: ["window": "all", "count": "down", "look": "bar"]),
            Block(kind: .reset, subject: .pool("p1"), width: .regular, options: ["window": "all", "look": "timer"]),
            Block(kind: .reset, subject: .pool("p1"), width: .regular, options: ["window": "short", "look": "strip"]),
            Block(kind: .pools, width: .wide, options: ["answer": "used", "window": "all", "look": "bar"]),
            Block(kind: .pools, width: .wide, options: ["answer": "left", "window": "all", "look": "ring"]),
            Block(kind: .pools, width: .wide, options: ["answer": "left", "window": "all", "look": "cells"]),
            Block(kind: .pools, width: .wide, options: ["answer": "outlook", "window": "short", "look": "bar"]),
            Block(kind: .accounts, width: .wide, options: ["window": "weekly"]),
        ]
        #expect(render(BlockStack(blocks: menuBlocks, content: content), size: CGSize(width: 340, height: 1400)).height > 200)

        let barBlocks: [Block] = [
            Block(kind: .used, subject: .pool("p1"), width: .regular, options: ["window": "all", "look": "bar"]),
            Block(kind: .reset, subject: .pool("p1"), width: .regular, options: ["window": "all", "count": "down", "look": "timer"]),
            Block(kind: .reset, subject: .pool("p1"), width: .regular, options: ["window": "short", "look": "bar"]),
        ]
        #expect(render(MenuBarStrip(blocks: barBlocks, content: content), size: CGSize(width: 360, height: 24)).width > 0)

        // Render Studio with every inspector selection & reordering callbacks wired.
        var studioLayout = Layout.standard
        _ = studioLayout.addColumn(to: "main", title: "Second", width: 320)
        let actions = StudioActions(
            reorderPools: { _ in },
            reorderAccounts: { _ in }
        )
        let selections: [StudioSelection?] = [
            nil,
            .menuItem("main"),
            .pool("p1"),
            .source("anth"),
            .source("oai"),
            .source("or"),
            .hoverPanel("pool-default"),
            .block("menu-pools"),
            .block("menu-accounts"),
        ]
        for sel in selections {
            let sz = render(
                InfiniteCanvasStudio(layout: .constant(studioLayout), content: content, actions: actions, selection: sel),
                size: CGSize(width: 1100, height: 760)
            )
            #expect(sz.width > 0 && sz.height > 0)
        }
    }
}
