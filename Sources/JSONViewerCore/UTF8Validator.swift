enum UTF8Validator {
    static func firstInvalidOffset(in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        let count = bytes.count
        var index = 0
        while index < count {
            let lead = bytes[index]
            if lead < 0x80 {
                index += 1
                continue
            }
            let continuationCount: Int
            var second: ClosedRange<UInt8> = 0x80...0xBF
            switch lead {
            case 0xC2...0xDF:
                continuationCount = 1
            case 0xE0:
                continuationCount = 2
                second = 0xA0...0xBF
            case 0xED:
                continuationCount = 2
                second = 0x80...0x9F
            case 0xE1...0xEF:
                continuationCount = 2
            case 0xF0:
                continuationCount = 3
                second = 0x90...0xBF
            case 0xF1...0xF3:
                continuationCount = 3
            case 0xF4:
                continuationCount = 3
                second = 0x80...0x8F
            default:
                return index
            }
            guard index + continuationCount < count, second.contains(bytes[index + 1]) else {
                return index
            }
            var offset = 2
            while offset <= continuationCount {
                guard bytes[index + offset] & 0xC0 == 0x80 else { return index }
                offset += 1
            }
            index += continuationCount + 1
        }
        return nil
    }
}
