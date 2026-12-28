import Testing
@testable import SidelightCore

@Test(arguments: [
    ("Ruf Mama an", "Mama", false), ("Rufe Max Muster an.", "Max Muster", false), ("FaceTime Mama", "Mama", true),
    ("Ruf Mama per FaceTime an", "Mama", true), ("Videoanruf mit Mama", "Mama", true), ("FaceTime Audio mit Mama", "Mama", false),
])
func anrufErkennen(_ input: String, _ name: String, _ video: Bool) {
    #expect(parser.parse(input) == [.call(name: name, handle: "", video: video)])
}

@Test func anrufImmerMitNachfrage() {
    #expect(parser.parse("FaceTime öffnen") != [.call(name: "öffnen", handle: "", video: true)])
    #expect(Safety.assess(.call(name: "Mama", handle: "+431", video: false)) == .confirm)
    #expect(Safety.assess(.call(name: "Mama", handle: "", video: false)) != .confirm)
    #expect(Safety.assess(.click(ElementInfo(app: "FaceTime", bundleID: "com.apple.FaceTime", role: "AXButton", label: "Neu"))) == .confirm)
}

@Test func kontaktNieRaten() throws {
    let book = [
        CallBook.Entry(name: "Anna Berg", aliases: ["Anna", "Mama"], phones: [("_$!<Home>!$_", "01 111"), ("_$!<Mobile>!$_", "+43 660 222")]),
        CallBook.Entry(name: "Max Eins", aliases: ["Max"], phones: [("", "111")]),
        CallBook.Entry(name: "Max Zwei", aliases: ["Max"], phones: [("", "222")]),
        CallBook.Entry(name: "Zwei Handys", phones: [("iPhone", "1"), ("iPhone", "2")]),
    ]
    #expect(try CallBook.pick("mama", from: book).handle == "+43660222")
    #expect(try CallBook.pick("Max Zwei", from: book).handle == "222")
    for name in ["Max", "Zwei Handys", "Niemand"] {
        #expect(throws: CallBook.Problem.self) { try CallBook.pick(name, from: book) }
    }
    #expect(CallBook.direct("+43 660 / 12-34") == "+436601234")
    #expect(CallBook.direct("a@b.at") == "a@b.at")
    #expect(CallBook.direct("Mama") == nil)
    #expect(CallBook.direct("x?y@b.at") == nil)
}
