import XCTest
import NuzevaLibrary

/// One small file per format YouTube serves, and the errors that must never look like an empty transcript.
final class CaptionFormatTests: XCTestCase {
    func check(_ body: String, _ f: CaptionFormats.Format, _ want: [CaptionSegment], line: UInt = #line) throws {
        XCTAssertEqual(try CaptionFormats.parse(body), want, "detected", line: line); XCTAssertEqual(try CaptionFormats.parse(body, as: f), want, "given", line: line)
    }
    func testJSON3() throws {
        try check(#"{"wireMagic":"pb3","events":[{"tStartMs":0,"dDurationMs":9000,"id":1},{"tStartMs":1000,"dDurationMs":2000,"segs":[{"utf8":"Hello"},{"utf8":" there"}]},{"tStartMs":2990,"aAppend":1,"segs":[{"utf8":"\n"}]},{"tStartMs":3000,"dDurationMs":2000,"segs":[{"utf8":"Ice &amp; snow"}]}]}"#, .json3,
            [CaptionSegment(1000, 3000, "Hello there"), CaptionSegment(3000, 5000, "Ice & snow")])
        XCTAssertThrowsError(try CaptionFormats.parse(#"{"events":[]}"#)); XCTAssertThrowsError(try CaptionFormats.parse("{\"events\":[{"))
    }
    func testVTT() throws {
        try check("WEBVTT\nKind: captions\nLanguage: en\n\nNOTE made by hand\n\n1\n00:00:01.000 --> 00:00:03.000 align:start position:0%\n<00:00:01.200><c>Hello</c> there\n\n00:03.000 --> 00:05.500\nIce &amp; snow\n", .vtt,
            [CaptionSegment(1000, 3000, "Hello there"), CaptionSegment(3000, 5500, "Ice & snow")])
        // Rolling automatic captions show each line twice.
        XCTAssertEqual(try CaptionFormats.parse("WEBVTT\n\n00:00:01.000 --> 00:00:03.000\none\n\n00:00:03.000 --> 00:00:05.000\none\ntwo\n\n00:00:05.000 --> 00:00:07.000\ntwo\nthree\n").map(\.text), ["one", "two", "three"])
    }
    func testSRT() throws { try check("1\r\n00:00:01,000 --> 00:00:03,250\r\nHello there\r\n\r\n2\r\n01:00:04,000 --> 01:00:05,000\r\n42\r\n", .srt, [CaptionSegment(1000, 3250, "Hello there"), CaptionSegment(3_604_000, 3_605_000, "42")]) }
    func testSRV1() throws { try check(#"<?xml version="1.0" encoding="utf-8" ?><transcript><text start="1" dur="2.5">Hello &amp;#39;there&amp;#39;</text><text start="4.25" dur="1">Ice</text></transcript>"#, .srv1, [CaptionSegment(1000, 3500, "Hello 'there'"), CaptionSegment(4250, 5250, "Ice")]) }
    func testSRV2() throws { try check(#"<?xml version="1.0" encoding="utf-8" ?><timedtext><window t="0" id="1"/><text t="1000" d="2000" w="1">Hello</text><text t="4000" d="1000" w="1">Ice</text></timedtext>"#, .srv2, [CaptionSegment(1000, 3000, "Hello"), CaptionSegment(4000, 5000, "Ice")]) }
    func testSRV3() throws { try check(#"<?xml version="1.0" encoding="utf-8" ?><timedtext format="3"><head><ws id="0"/></head><body><w t="0" id="1"/><p t="1000" d="2000" w="1"><s ac="0">Hello</s><s t="200"> there</s></p><p t="4000" d="1000">Ice</p></body></timedtext>"#, .srv3, [CaptionSegment(1000, 3000, "Hello there"), CaptionSegment(4000, 5000, "Ice")]) }
    func testTTML() throws { try check(#"<?xml version="1.0" encoding="utf-8" ?><tt xmlns="http://www.w3.org/ns/ttml" xml:lang="en"><body><div><p begin="00:00:01.000" end="00:00:03.000">Hello<br/>there</p><p begin="4s" dur="1.5s">Ice</p></div></body></tt>"#, .ttml, [CaptionSegment(1000, 3000, "Hello there"), CaptionSegment(4000, 5500, "Ice")]) }
    func testBadBodiesAreErrorsNotEmptyTranscripts() {
        for b in ["", "   \n", "<html><body>Sign in to confirm you're not a bot</body></html>", "Too many requests", "WEBVTT\n\n", "<transcript><text start=\"1\">cut", "<!DOCTYPE t [<!ENTITY a \"b\">]><transcript><text start=\"1\" dur=\"1\">&a;</text></transcript>"] { XCTAssertThrowsError(try CaptionFormats.parse(b), b.prefix(30).description) }
        XCTAssertTrue(Captions.parse("not captions").isEmpty)
    }
}
