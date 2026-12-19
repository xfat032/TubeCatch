import Testing
@testable import TubeCatchCore

struct DurationFilterTests {
    @Test("时长筛选使用互斥区间")
    func mutuallyExclusiveRanges() {
        let cases: [(duration: Int, expected: [DurationFilter])] = [
            (0, []),
            (1, [.under5]),
            (299, [.under5]),
            (300, [.fiveTo20]),
            (1_199, [.fiveTo20]),
            (1_200, [.twentyTo60]),
            (3_599, [.twentyTo60]),
            (3_600, [.hourOrMore])
        ]

        for item in cases {
            let matches = DurationFilter.allCases.filter {
                $0 != .all && $0.includes(durationSeconds: item.duration)
            }
            #expect(matches == item.expected)
        }
    }

    @Test("不限包含未知时长和所有有效时长")
    func allIncludesEveryDuration() {
        #expect(DurationFilter.all.includes(durationSeconds: 0))
        #expect(DurationFilter.all.includes(durationSeconds: 300))
        #expect(DurationFilter.all.includes(durationSeconds: 3_600))
    }

    @Test("时长筛选显示用户可理解的区间")
    func titlesUseRanges() {
        #expect(DurationFilter.allCases.map(\.title) == [
            "不限",
            "5分钟内",
            "5-20分钟",
            "20-60分钟",
            "1小时以上"
        ])
    }
}
