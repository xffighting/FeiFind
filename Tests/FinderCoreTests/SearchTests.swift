import Foundation
import Testing
@testable import FinderCore

struct SearchTests {
    let card = Entry(path: "/文稿/业务 订单/全部候选名片.xlsx")
    let bid = Entry(path: "/文稿/客户/报价-SJ20261212-X3.XLSX", modified: .distantPast)
    let dir = Entry(path: "/文稿/客户", kind: .folder)
    let app = Entry(path: "/Applications/Preview.app", kind: .app)

    @Test func testPinyinFragmentsAndAND() {
        let engine = Search([card, bid, dir, app])
        for text in ["候选名片", "hxMP", "houxuanmingpian", "xlsx 订单 选名", "业务  hxmp", "/文稿/业务", "全部候选名片.xlsx"] {
            #expect(engine.results(Query(text: text)) == [card])
        }
        for text in ["261212-x", "客户 报价 xlsx", "sj2026", "客户/报", "bj-sj"] {
            #expect(engine.results(Query(text: text)) == [bid])
        }
        #expect(engine.results(Query(text: "报价 订单")) == [])
        #expect(engine.results(Query(text: "preview")) == [app])
    }

    @Test func testRankingAndEmpty() {
        let a = Entry(path: "/x/客户.xlsx"), b = Entry(path: "/y/客户.xlsx")
        let longer = Entry(path: "/y/客户.xlsx.bak")
        let engine = Search([longer, a, b, bid, dir])
        #expect(engine.results(Query()).isEmpty)
        var prefs = Preferences()
        prefs.favorites = [b.path, longer.path]; prefs.record(a.path)
        #expect(Set(engine.results(Query(), prefs).map(\.path)) == Set([a.path, b.path, longer.path]))
        #expect(engine.results(Query(text: "客户.xlsx"), prefs, limit: 2) == [b,a])
        #expect(engine.results(Query(text: "客户"), prefs).first == dir)
        #expect(engine.results(Query(text: "客户"), prefs).last == bid)
        prefs.favorites = []; #expect(engine.results(Query(text: "客户.xlsx"), prefs).first == a)
        prefs.history.removeAll(); #expect(engine.results(Query(), prefs).isEmpty)
    }

    @Test func testFilterAndCancellation() {
        let engine = Search([card, bid, dir, app])
        #expect(engine.results(Query(kind: .folder)) == [dir])
        #expect(engine.results(Query(text: "xlsx", folder: "/文稿/客户")) == [bid])
        #expect(engine.results(Query(text: "xlsx", folder: "/文稿/客")) == [])
        #expect(engine.results(Query(text: "xlsx", since: .now.addingTimeInterval(-60))) == [card])
        #expect(engine.results(Query(text: "xlsx"), cancelled: { true }) == [])
        #expect(engine.results(Query(text: "xlsx"), limit: 0) == [])
    }
}
