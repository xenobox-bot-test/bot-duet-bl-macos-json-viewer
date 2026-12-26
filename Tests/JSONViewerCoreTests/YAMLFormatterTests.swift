import XCTest
@testable import JSONViewerCore

final class YAMLFormatterTests: XCTestCase {
    private let sample = #"""
    {"apiVersion":"apps/v1","kind":"Deployment","spec":{"replicas":2,"paused":false,"note":null,
    "containers":[{"name":"api","args":["--port","8080"],"env":[],"limits":{}}],"grid":[[1,2],[3.5e2]]},
    "script":"#!/bin/sh\necho hi\n\nexit 0\n","last":"one\ntwo","answer":"yes","on":"a: b","빈칸 키":" x","":"","time":"10:05"}
    """#

    func testWritesBlocks() throws {
        XCTAssertEqual(YAMLFormatter().string(from: try JSONParser().parse(sample)), """
        apiVersion: apps/v1
        kind: Deployment
        spec:
          replicas: 2
          paused: false
          note: null
          containers:
            - name: api
              args:
                - "--port"
                - "8080"
              env: []
              limits: {}
          grid:
            - - 1
              - 2
            - - 3.5e2
        script: |
          #!/bin/sh
          echo hi

          exit 0
        last: |-
          one
          two
        answer: "yes"
        "on": "a: b"
        빈칸 키: " x"
        "": ""
        time: "10:05"

        """)
        XCTAssertEqual(YAMLFormatter().string(from: .array([])), "[]\n")
        XCTAssertEqual(YAMLFormatter().string(from: .string("a\nb")), "\"a\\nb\"\n")
    }

    func testRubyReadsTheSameValues() throws {
        let ruby = URL(fileURLWithPath: "/usr/bin/ruby")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: ruby.path), "This Mac has no YAML reader to test with")
        let texts = [
            "plain", "null", "~", "- a", "a - b", "x: y", "x #y", "#z", "'q'", "\"q\"", "tab\there", " lead", "trail ",
            "*a", "&a", "!t", "%d", "@b", "`c`", "{", "[", ">", "|", "?", "1", "1.5", "0x1F", "2026-12-26", "a\n\nb\n",
            "\nfirst", " in\nout", "end\n\n", "cr\r\nlf", "줄\n바꿈", "emoji 👩‍💻", "\u{1}", "\u{2028}x\ny", "No", "a\\b"
        ]
        let value = JSONValue.object([
            JSONMember(key: "list", value: .array(texts.map(JSONValue.string))),
            JSONMember(key: "keys", value: .object(texts.map { JSONMember(key: $0, value: .string($0)) })),
            JSONMember(key: "deep", value: .array([.array([.object([JSONMember(key: "t", value: .string("a\nb"))])])]))
        ])
        let process = Process()
        process.executableURL = ruby
        process.arguments = ["-ryaml", "-rjson", "-e", "STDOUT.write JSON.generate(YAML.load(STDIN.read.force_encoding('UTF-8')))"]
        let (input, output) = (Pipe(), Pipe())
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(YAMLFormatter().string(from: value).utf8))
        try input.fileHandleForWriting.close()
        let answer = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(try JSONParser().parse(answer), value)
    }

    func testFormatsDocumentsAndLogs() throws {
        let formatter = JSONFormatter(style: .yaml, sortsKeys: true)
        XCTAssertEqual(formatter.string(from: try JSONParser().parse(#"{"b":[{"d":1,"c":2}],"a":"x"}"#)), """
        a: x
        b:
          - c: 2
            d: 1

        """)
        let lines = try ViewerDocument(data: Data("{\"b\":1,\"a\":[]}\nready\n{\"c\":null}\n".utf8), format: .lines)
        let text = lines.formatted(with: formatter)
        XCTAssertEqual(text, "---\na: []\nb: 1\n# ready\n---\nc: null")
        XCTAssertEqual(try YAMLParser().parse(text), .array([
            .object([JSONMember(key: "a", value: .array([])), JSONMember(key: "b", value: .number(JSONNumber(literal: "1")))]),
            .object([JSONMember(key: "c", value: .null)])
        ]))
    }
}
