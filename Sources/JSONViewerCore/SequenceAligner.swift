struct SequenceAligner {
    typealias Pair = (left: Int, right: Int)

    static let tableLimit = 4_000_000

    let left: [Int]
    let right: [Int]

    func pairs() -> [Pair] {
        var output: [Pair] = []
        align(left.indices, right.indices, into: &output)
        return output
    }

    private func align(_ leftRange: Range<Int>, _ rightRange: Range<Int>, into output: inout [Pair]) {
        var leftLower = leftRange.lowerBound
        var rightLower = rightRange.lowerBound
        var leftUpper = leftRange.upperBound
        var rightUpper = rightRange.upperBound
        while leftLower < leftUpper, rightLower < rightUpper, left[leftLower] == right[rightLower] {
            output.append((leftLower, rightLower))
            leftLower += 1
            rightLower += 1
        }
        var suffix = 0
        while leftLower < leftUpper, rightLower < rightUpper, left[leftUpper - 1] == right[rightUpper - 1] {
            leftUpper -= 1
            rightUpper -= 1
            suffix += 1
        }
        if leftLower < leftUpper, rightLower < rightUpper {
            let leftMiddle = leftLower..<leftUpper
            let rightMiddle = rightLower..<rightUpper
            if leftMiddle.count <= SequenceAligner.tableLimit / rightMiddle.count {
                appendCommonSubsequence(leftMiddle, rightMiddle, into: &output)
            } else {
                alignBetweenUniqueElements(leftMiddle, rightMiddle, into: &output)
            }
        }
        for offset in 0..<suffix {
            output.append((leftUpper + offset, rightUpper + offset))
        }
    }

    private func alignBetweenUniqueElements(
        _ leftRange: Range<Int>,
        _ rightRange: Range<Int>,
        into output: inout [Pair]
    ) {
        let anchors = longestIncreasingRun(of: uniquePairs(leftRange, rightRange))
        guard !anchors.isEmpty else { return }
        var leftStart = leftRange.lowerBound
        var rightStart = rightRange.lowerBound
        for anchor in anchors {
            align(leftStart..<anchor.left, rightStart..<anchor.right, into: &output)
            output.append(anchor)
            leftStart = anchor.left + 1
            rightStart = anchor.right + 1
        }
        align(leftStart..<leftRange.upperBound, rightStart..<rightRange.upperBound, into: &output)
    }

    private func uniquePairs(_ leftRange: Range<Int>, _ rightRange: Range<Int>) -> [Pair] {
        let leftPositions = uniquePositions(in: left, leftRange)
        let rightPositions = uniquePositions(in: right, rightRange)
        return leftRange.compactMap { position in
            guard leftPositions[left[position]] == position, let match = rightPositions[left[position]] else {
                return nil
            }
            return (position, match)
        }
    }

    private func uniquePositions(in values: [Int], _ range: Range<Int>) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for position in range { counts[values[position], default: 0] += 1 }
        var positions: [Int: Int] = [:]
        for position in range where counts[values[position]] == 1 { positions[values[position]] = position }
        return positions
    }

    private func longestIncreasingRun(of pairs: [Pair]) -> [Pair] {
        var tails: [Int] = []
        var previous = [Int](repeating: -1, count: pairs.count)
        for index in pairs.indices {
            var low = 0
            var high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if pairs[tails[middle]].right < pairs[index].right {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            if low > 0 { previous[index] = tails[low - 1] }
            if low == tails.count {
                tails.append(index)
            } else {
                tails[low] = index
            }
        }
        var result: [Pair] = []
        var cursor = tails.last ?? -1
        while cursor >= 0 {
            result.append(pairs[cursor])
            cursor = previous[cursor]
        }
        return result.reversed()
    }

    private func appendCommonSubsequence(
        _ leftRange: Range<Int>,
        _ rightRange: Range<Int>,
        into output: inout [Pair]
    ) {
        let rows = leftRange.count
        let columns = rightRange.count
        let width = columns + 1
        var lengths = [Int32](repeating: 0, count: (rows + 1) * width)
        for row in stride(from: rows - 1, through: 0, by: -1) {
            for column in stride(from: columns - 1, through: 0, by: -1) {
                let index = row * width + column
                lengths[index] = left[leftRange.lowerBound + row] == right[rightRange.lowerBound + column]
                    ? lengths[index + width + 1] + 1
                    : max(lengths[index + width], lengths[index + 1])
            }
        }
        var row = 0
        var column = 0
        while row < rows, column < columns {
            let index = row * width + column
            if left[leftRange.lowerBound + row] == right[rightRange.lowerBound + column] {
                output.append((leftRange.lowerBound + row, rightRange.lowerBound + column))
                row += 1
                column += 1
            } else if lengths[index + width] >= lengths[index + 1] {
                row += 1
            } else {
                column += 1
            }
        }
    }
}
