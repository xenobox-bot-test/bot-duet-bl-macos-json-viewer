import JSONViewerCore
import XCTest

final class ZstdPerformanceTests: XCTestCase {
    private let part = """
    KLUv/WT1JK0gADpBVAgfsGk6DMMCIJ8uw2sMSUNeu8K5aNlJJilTkuOjvUkUBJgAcgByAJwU35lUYqYL0Yi1WRMiUtN4fY60WA+h2rMwCfFSrs
    1JFe1IeyG5JTGXID/m2mPx3bHNMt91GZJKZMjO+Fs3Lo09n3PoJdPYWzymOGjgwMEDKyvWTMbvZuDAgIQBoBAODQ8iwAUMGSpYyIDAwIMHDwsa
    BDQ0OMAgQYNDg4KHCA8KGgQ0FAiHCAKVAbIBJCENDg0PCxJAaJgQQ85wiDqyTJRzOonsbebyFDd6/TyGIxJVNxmLYlFr4t1DUqLRqaShz9Jq46
    2YKKn1GhGThKlzvTGtchFWncXV0PiXmy7lmKJ/Zs/6qJxaUxOOpkQ5Ui5WZ6uXxsF3U/rJJPFqiBxFf1VFworvcZwT8boNr5bDl0mnxYpc8oMe
    nuUNNT5izlG+wknX9RJDyrBmPq9Erg2nvvkhqZFfsXOIZP9UexJH0TXOQk6XIqPhjI2RTjptu1XkqZmg154kQkUMccfDRVErOlV1ToboIXQ3OP
    IlG0c4bCgP8elx+ZTIzI1DpiQHFLaS8uhnbZVELzlOe4oqpIZiU3W6QameZeNUErGp15QIUcxTqzvSwyUy1fqDrklxnrSouZsGZYYlKpJm5NvZ
    IrW6v+Dv2qOsg856jdagmhFZuTMMCaIZtURmiia2pbwlkp5MiUg1KGScKpIFXxL2W+4UBYFqqBFAHbhWYT8OwTEJRFSpagwSQBBIlAQKwSMEJw
    jEKcLAD1MYLKbnUIGqYW9huhILg5krAwlM0x+tkEnf0/h36SWpcl+LiQA3mOFoBlYB5SnCq6vMqf8lF97yNrCQbmaw9y8xYFU1axFeQ1xz8eWl
    kpZiOWURPpD7pGqAw1XSKCUGlnCw204MQMoobKJlMUxfdoT5zKsAyg4QBfXD/aWIKSopkql1NvAAraKvB1M9OVeQGl/502nEsV9iqqbRZkComy
    JsXErIEV25TV8tJoaQEm9i/zJEoaOjyqGKPrjE5Q0ItqeKVBYU+CrGBiVdTBUJ2t/AaeUSC5CewmpBUVd/PG/1VnWszOIHtcFxUmJNSjN1TW3Q
    rVNyqFppjkG93NWkRWr3V6/8SB+dAhT30gNphcbIBBn0hiqHep7BbasulD+AAjvVQ0s9hQAIveo5SgnAtdRFimqK9v4+CMlpv8LgkvJTPt2SiR
    /2oypA0CWiGLbSqT94KhrAvh21JCIK5ScvdYDw3ERKTHl2aH4GVkTG0DVMxDQpZnqqLVXA6QpMWOuCQQs66lUrVlp3CFe+2iedqRkpelQgmzzp
    azxBtiYN1se/cImrxcCoaySgmZVuAPilE1KQi+mH/fGvfPYB0yrxYhRy+rUTk64iYI5jT+BAFwobwO/EAVUBohror/XB
    """

    func testUnpacksLargeLog() throws {
        let part = try XCTUnwrap(Data(base64Encoded: self.part, options: .ignoreUnknownCharacters))
        var data = Data()
        for _ in 0..<3_000 { data.append(part) }
        let (unpacked, seconds) = try Measurement.seconds("unpack zst log of \(3_000 * 9_717 / 1_000_000) MB") {
            try CompressedFormat.zstd.decode(data)
        }
        XCTAssertEqual(unpacked.count, 3_000 * 9_717)
        XCTAssertLessThan(seconds, 3)
    }
}
