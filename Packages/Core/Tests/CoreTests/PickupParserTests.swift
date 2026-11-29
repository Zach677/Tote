import Core
import Foundation
import Testing

@Suite("PickupParser")
struct PickupParserTests {
    private let parser = PickupParser()

    // MARK: - All Five Physical Groups

    @Test("Parses all five channels with station labels and codes")
    func parsesAllFiveChannels() throws {
        let cases: [(text: String, channel: PickupChannel, code: String, station: String)] = [
            (
                "【多多驿站】您的包裹已到达Demo Station B，取件码12-3-0000，请及时领取。",
                .station,
                "12-3-0000",
                "Demo Station B"
            ),
            (
                "【宜小集】您的包裹已存入Sample Locker A1，凭开柜码A03-8821开柜。",
                .locker,
                "A03-8821",
                "Sample Locker A1"
            ),
            (
                "【菜鸟驿站】您的包裹已到North Pickup Point，凭取件码4-2-1048领取。",
                .station,
                "4-2-1048",
                "North Pickup Point"
            ),
            (
                "【京东快递】您的包裹JD0000000000000已送达South Station，提货码5-1-2207。",
                .jd,
                "5-1-2207",
                "South Station"
            ),
            (
                "【顺丰速运】您的快件SF0000000000000已存放至West Gate Point，取件码3-2-0091。",
                .sfExpress,
                "3-2-0091",
                "West Gate Point"
            ),
            (
                "【校园快递点】您的包裹已到达East Point，核销码C2-15-08，请尽快取件。",
                .other,
                "C2-15-08",
                "East Point"
            ),
        ]

        for item in cases {
            let drafts = parser.parse(item.text)
            let draft = try #require(drafts.first, "Expected a draft for: \(item.text)")
            #expect(drafts.count == 1)
            #expect(draft.channel == item.channel)
            #expect(draft.pickupCode == item.code)
            #expect(draft.stationLabel == item.station)
        }
    }

    @Test("Parses English station and locker messages")
    func parsesEnglishMessages() throws {
        let cainiao = try #require(
            parser.parse("Cainiao: Your parcel arrived at North Pickup Point. Pickup code: 4-2-1048").first
        )
        #expect(cainiao.channel == .station)
        #expect(cainiao.pickupCode == "4-2-1048")
        #expect(cainiao.stationLabel == "North Pickup Point")

        let yixiaoji = try #require(
            parser.parse("Yixiaoji locker ready at Sample Locker A1, code: B12-0457").first
        )
        #expect(yixiaoji.channel == .locker)
        #expect(yixiaoji.pickupCode == "B12-0457")
        #expect(yixiaoji.stationLabel == "Sample Locker A1")

        let duoduo = try #require(
            parser.parse("Duoduo Station delivered to Demo Station B, code 1-2345").first
        )
        #expect(duoduo.channel == .station)
        #expect(duoduo.pickupCode == "1-2345")
        #expect(duoduo.stationLabel == "Demo Station B")
    }

    @Test("Classifies additional station and locker brands into station and locker groups")
    func parsesAdditionalStationAndLockerBrands() throws {
        let cases: [(text: String, expectedChannel: PickupChannel)] = [
            ("【兔喜生活】您的包裹已到达Sample Station，取件码12-3-0000。", .station),
            ("【妈妈驿站】您的包裹已到达Sample Station，取件码12-3-0000。", .station),
            ("【近邻宝驿站】您的包裹已到达Sample Station，取件码12-3-0000。", .station),
            ("【校园驿站】您的包裹已到达Sample Station，取件码12-3-0000。", .station),
            ("【丰巢】您的顺丰快件SF0000000000000已存入Sample Locker A1，取件码884210。", .locker),
            ("【近邻宝】您的包裹已存入智能柜，开柜码A03-8821。", .locker),
            ("【快递通知】您的包裹已存入自提柜，凭884210取件。", .locker),
            ("Parcel delivered to Smart Locker A1, pickup code 884210.", .locker),
        ]

        for item in cases {
            let draft = try #require(parser.parse(item.text).first, "Expected draft for: \(item.text)")
            #expect(draft.channel == item.expectedChannel, "Wrong channel for: \(item.text)")
        }
    }

    // MARK: - Pickup Point Precedence Over Carrier Prefix

    @Test("Explicit pickup point overrides carrier brands while JD and SF stations keep courier group")
    func stationOverridesCarrier() throws {
        let sfAtDuoduo = """
        【多多驿站】您的顺丰包裹(SF0000000000000)已到达Demo Station B，取件码12-3-0000。
        """
        let duoduoDraft = try #require(parser.parse(sfAtDuoduo).first)
        #expect(duoduoDraft.channel == .station)
        #expect(duoduoDraft.pickupCode == "12-3-0000")
        #expect(duoduoDraft.trackingNumber == "SF0000000000000")
        #expect(duoduoDraft.stationLabel == "Demo Station B")

        let jdAtCainiao = """
        【菜鸟驿站】您的京东快递JD0000000000000已到North Pickup Point，取件码4-2-1048。
        """
        let cainiaoDraft = try #require(parser.parse(jdAtCainiao).first)
        #expect(cainiaoDraft.channel == .station)
        #expect(cainiaoDraft.pickupCode == "4-2-1048")
        #expect(cainiaoDraft.trackingNumber == "JD0000000000000")

        let pddAtLocker = """
        拼多多买的包裹已存入宜小集Sample Locker A1，开柜码A03-8821
        """
        let lockerDraft = try #require(parser.parse(pddAtLocker).first)
        #expect(lockerDraft.channel == .locker)
        #expect(lockerDraft.pickupCode == "A03-8821")

        let jdServiceStation = """
        【京东快递】您的包裹已到达Sample Plaza京东快递服务站，取件码C3-0000。
        """
        let jdServiceDraft = try #require(parser.parse(jdServiceStation).first)
        #expect(jdServiceDraft.channel == .jd)
        #expect(jdServiceDraft.pickupCode == "C3-0000")

        let jdYizhan = """
        【京东物流】您的包裹已到达京东驿站，取件码C3-0000。
        """
        let jdYizhanDraft = try #require(parser.parse(jdYizhan).first)
        #expect(jdYizhanDraft.channel == .jd)

        let sfYizhan = """
        【顺丰速运】您的快件已到达顺丰驿站，取件码3-2-0091。
        """
        let sfYizhanDraft = try #require(parser.parse(sfYizhan).first)
        #expect(sfYizhanDraft.channel == .sfExpress)
    }

    // MARK: - Real-World Station Extraction Edge Cases

    @Test("Extracts clean station labels before Chinese stop words and after parenthesized location tags")
    func parsesRealWorldStationExtractionEdgeCases() throws {
        let jdDiguanjia = "【递管家】请凭取件码C3-0000到Sample Plaza京东快递取走您的京东快递包裹"
        let jdDraft = try #require(parser.parse(jdDiguanjia).first)
        #expect(jdDraft.channel == .jd)
        #expect(jdDraft.pickupCode == "C3-0000")
        #expect(jdDraft.stationLabel == "Sample Plaza京东快递")

        let jituMovedShelf = "【极兔速递】您在Sample Station多多驿站的包裹移到新货架，凭42-1-0000提货"
        let jituDraft = try #require(parser.parse(jituMovedShelf).first)
        #expect(jituDraft.channel == .station)
        #expect(jituDraft.pickupCode == "42-1-0000")
        #expect(jituDraft.stationLabel == "Sample Station多多驿站")

        let ytoWaiting = "【圆通快递】您的包裹等您很久啦，凭41-8-0000至Sample Station多多驿站尽早取"
        let ytoWaitingDraft = try #require(parser.parse(ytoWaiting).first)
        #expect(ytoWaitingDraft.channel == .station)
        #expect(ytoWaitingDraft.pickupCode == "41-8-0000")
        #expect(ytoWaitingDraft.stationLabel == "Sample Station多多驿站")

        let ytoParenthesizedTag = "【圆通速递】您的生鲜快递YT0000000000000在(代收点)Sample Station多多驿站已经等很久啦！已取走请忽略"
        let ytoFreshDraft = try #require(parser.parse(ytoParenthesizedTag).first)
        #expect(ytoFreshDraft.channel == .station)
        #expect(ytoFreshDraft.isTrackingOnly)
        #expect(ytoFreshDraft.trackingNumber == "YT0000000000000")
        #expect(ytoFreshDraft.stationLabel == "Sample Station多多驿站")

        let fullwidthParenTag = "【快递提醒】您的包裹在（代收点）Sample Station滞留超过2天，取件码12-3-0000"
        let fullwidthParenDraft = try #require(parser.parse(fullwidthParenTag).first)
        #expect(fullwidthParenDraft.pickupCode == "12-3-0000")
        #expect(fullwidthParenDraft.stationLabel == "Sample Station")

        let pleaseTimely = "【菜鸟驿站】您的包裹已到North Pickup Point请及时取件，取件码4-2-1048"
        let timelyDraft = try #require(parser.parse(pleaseTimely).first)
        #expect(timelyDraft.channel == .station)
        #expect(timelyDraft.stationLabel == "North Pickup Point")
    }

    // MARK: - Multi-Parcel Paste

    @Test("Parses multiple SMS blocks separated by blank lines or headers")
    func parsesMultiBlockSMS() {
        let text = """
        【多多驿站】您的包裹已到达Demo Station B，取件码12-3-0000。

        【宜小集】您的包裹已存入Sample Locker A1，取件码A03-8821。
        【菜鸟驿站】您的包裹已到North Pickup Point，取件码4-2-1048。
        """

        let drafts = parser.parse(text)
        #expect(drafts.count == 3)
        #expect(drafts.map(\.channel) == [.station, .locker, .station])
        #expect(drafts.map(\.pickupCode) == ["12-3-0000", "A03-8821", "4-2-1048"])
        #expect(drafts.map(\.stationLabel) == ["Demo Station B", "Sample Locker A1", "North Pickup Point"])
    }

    @Test("Parses multiple codes inside one SMS and family-forwarded lists")
    func parsesMultiCodeMessageAndFamilyList() {
        let singleSMS = "【多多驿站】您的2个包裹已到达Demo Station B，取件码12-3-0000、4-2-1048，请及时领取。"
        let smsDrafts = parser.parse(singleSMS)
        #expect(smsDrafts.count == 2)
        #expect(smsDrafts.map(\.pickupCode) == ["12-3-0000", "4-2-1048"])
        #expect(smsDrafts.allSatisfy { $0.channel == .station && $0.stationLabel == "Demo Station B" })

        let familyPreamble = """
        今天两个快递到了菜鸟驿站：
        12-3-0000
        4-2-1048
        """
        let familyDrafts = parser.parse(familyPreamble)
        #expect(familyDrafts.count == 2)
        #expect(familyDrafts.map(\.pickupCode) == ["12-3-0000", "4-2-1048"])
        #expect(familyDrafts.allSatisfy { $0.channel == .station })
    }

    @Test("Keeps multi-line single SMS fields together while splitting bare lists")
    func multiLineSMSVsBareList() throws {
        let multiLineSMS = """
        【多多驿站】您的包裹已到达Demo Station B
        取件码：12-3-0000
        运单号：YT0000000000000
        """
        let smsDrafts = parser.parse(multiLineSMS)
        let combined = try #require(smsDrafts.first)
        #expect(smsDrafts.count == 1)
        #expect(combined.channel == .station)
        #expect(combined.pickupCode == "12-3-0000")
        #expect(combined.trackingNumber == "YT0000000000000")
        #expect(combined.stationLabel == "Demo Station B")

        let bareList = """
        12-3-0000
        4-2-1048
        YT0000000000000
        """
        let listDrafts = parser.parse(bareList)
        #expect(listDrafts.count == 3)
        #expect(listDrafts[0].pickupCode == "12-3-0000")
        #expect(listDrafts[1].pickupCode == "4-2-1048")
        #expect(listDrafts[2].isTrackingOnly)
        #expect(listDrafts[2].trackingNumber == "YT0000000000000")
    }

    // MARK: - Standalone Codes & Fullwidth Normalization

    @Test("Parses standalone pickup codes, infers channel from bare code formats, and handles channel shorthand")
    func parsesStandaloneCodes() throws {
        let shelfCode = try #require(parser.parse("12-3-0000").first)
        #expect(shelfCode.pickupCode == "12-3-0000")
        #expect(shelfCode.channel == .station)

        let jdTwoPart = try #require(parser.parse("A03-8821").first)
        #expect(jdTwoPart.pickupCode == "A03-8821")
        #expect(jdTwoPart.channel == .jd)

        let jdShort = try #require(parser.parse("A3-1048").first)
        #expect(jdShort.pickupCode == "A3-1048")
        #expect(jdShort.channel == .jd)

        let lockerEightDigit = try #require(parser.parse("05240000").first)
        #expect(lockerEightDigit.pickupCode == "05240000")
        #expect(lockerEightDigit.channel == .locker)

        let sfFourDigit = try #require(parser.parse("4821").first)
        #expect(sfFourDigit.pickupCode == "4821")
        #expect(sfFourDigit.channel == .sfExpress)

        let sfLeadingZero = try #require(parser.parse("0319").first)
        #expect(sfLeadingZero.pickupCode == "0319")
        #expect(sfLeadingZero.channel == .sfExpress)

        let sixDigit = try #require(parser.parse("884210").first)
        #expect(sixDigit.pickupCode == "884210")
        #expect(sixDigit.channel == .other)

        let explicitOverride = try #require(parser.parse("【宜小集】取件码 A3-1048").first)
        #expect(explicitOverride.channel == .locker)

        let multiBareList = parser.parse("12-3-0000\n05240000\nA3-1048\n4821")
        #expect(multiBareList.map(\.channel) == [.station, .locker, .jd, .sfExpress])

        // Physical pickup-point code shapes outrank courier tracking prefixes when no explicit brand is stated.
        let sfWaybillWithShelfCode = try #require(parser.parse("SF0000000000000 取件码12-3-4567").first)
        #expect(sfWaybillWithShelfCode.channel == .station)

        let jdWaybillWithLockerCode = try #require(parser.parse("JD0000000000000 取件码05240000").first)
        #expect(jdWaybillWithLockerCode.channel == .locker)

        let shorthands: [(input: String, expectedChannel: PickupChannel)] = [
            ("宜小集 884210", .locker),
            ("快递柜 884210", .locker),
            ("智能柜 884210", .locker),
            ("丰巢 884210", .locker),
            ("Locker 884210", .locker),
            ("驿站 884210", .station),
            ("Station 884210", .station),
            ("顺丰 4821", .sfExpress),
        ]

        for item in shorthands {
            let draft = try #require(parser.parse(item.input).first, "Expected draft for: \(item.input)")
            #expect(draft.channel == item.expectedChannel, "Wrong channel for: \(item.input)")
            #expect(draft.pickupCode == (item.input.contains("4821") ? "4821" : "884210"))
        }
    }

    @Test("Normalizes fullwidth digits, letters, and dashes")
    func normalizesFullwidthCharacters() throws {
        let text = "【宜小集】开柜码：Ａ０３—８８２１，运单号：ＳＦ０００００００００００００"
        let draft = try #require(parser.parse(text).first)
        #expect(draft.channel == .locker)
        #expect(draft.pickupCode == "A03-8821")
        #expect(draft.trackingNumber == "SF0000000000000")

        let fullwidthShelf = try #require(parser.parse("１２－３－００００").first)
        #expect(fullwidthShelf.pickupCode == "12-3-0000")
    }

    // MARK: - Tracking-Only Waybills

    @Test("Extracts carrier-prefixed, labeled, and standalone numeric waybills")
    func extractsTrackingNumbers() throws {
        let cases: [(input: String, tracking: String, channel: PickupChannel)] = [
            ("SF0000000000000", "SF0000000000000", .sfExpress),
            ("JD0000000000000", "JD0000000000000", .jd),
            ("JDVA0000000000", "JDVA0000000000", .jd),
            ("YT0000000000000", "YT0000000000000", .other),
            ("JT0000000000000", "JT0000000000000", .other),
            ("DPK000000000000", "DPK000000000000", .other),
            ("EA000000000CN", "EA000000000CN", .other),
            ("75000000000000", "75000000000000", .other),
            ("快递单号：7700000000000", "7700000000000", .other),
        ]

        for item in cases {
            let drafts = parser.parse(item.input)
            let draft = try #require(drafts.first, "Expected tracking draft for: \(item.input)")
            #expect(drafts.count == 1)
            #expect(draft.isTrackingOnly)
            #expect(draft.trackingNumber == item.tracking)
            #expect(draft.channel == item.channel)
        }
    }

    // MARK: - Intra-Input Deduplication

    @Test("Deduplicates repeated codes and merges tracking-only with code message in one paste")
    func deduplicatesIntraInput() throws {
        let repeated = "【多多驿站】取件码12-3-0000，请凭12-3-0000到Demo Station B领取。"
        let repeatedDrafts = parser.parse(repeated)
        #expect(repeatedDrafts.count == 1)
        #expect(repeatedDrafts[0].pickupCode == "12-3-0000")

        let pairedPaste = """
        YT0000000000000

        【多多驿站】您的包裹YT0000000000000已到达Demo Station B，取件码12-3-0000。
        """
        let merged = parser.parse(pairedPaste)
        let draft = try #require(merged.first)
        #expect(merged.count == 1)
        #expect(draft.channel == .station)
        #expect(draft.pickupCode == "12-3-0000")
        #expect(draft.trackingNumber == "YT0000000000000")
        #expect(draft.stationLabel == "Demo Station B")

        let crossBrandStationPaste = """
        【多多驿站】您的包裹已到达Demo Station B，取件码12-3-0000。
        【菜鸟驿站】您的包裹已到North Pickup Point，取件码12-3-0000。
        """
        let crossBrandMerged = parser.parse(crossBrandStationPaste)
        #expect(crossBrandMerged.count == 1)
        #expect(crossBrandMerged[0].channel == .station)
        #expect(crossBrandMerged[0].pickupCode == "12-3-0000")
    }

    // MARK: - False-Positive Rejections

    @Test(
        "Rejects empty text, dates, times, prices, phones, OTPs, and plain conversation",
        arguments: [
            "",
            "   \n\t  ",
            "2026-11-26",
            "11-26",
            "18:20",
            "营业时间 08:30-21:00",
            "¥29.90",
            "一共 29.9元",
            "13800000000",
            "138-0000-0000",
            "取件码：138-000-00000",
            "取件码：11-26",
            "联系电话 138-0000-0000 客服 400-000-0000",
            "您的登录验证码是123456，5分钟内有效。",
            "Verification code: 654321",
            "Your invite code is AB1234",
            "Use referral code: 884210",
            "Can you get the blue box for me later? Thanks!",
            "2026",
            "Pick up in 3-day window for Phase-1.",
            "86-138****0000",
            "+86-138****0000",
            "138****0000",
            "86-13800000000",
            "订单编号 2690000000000000",
        ]
    )
    func rejectsFalsePositives(input: String) {
        #expect(parser.parse(input).isEmpty, "Unexpected parse result for: \(input)")
    }

    @Test("Ignores phone numbers, times, and dates inside a real pickup SMS")
    func ignoresNoiseInsideRealSMS() throws {
        let sms = """
        【菜鸟驿站】2026-11-26 18:20 您的尾号0000包裹已到达North Pickup Point（营业时间08:30-21:00），取件码4-2-1048，详询13800000000，超期2.5元/天。
        """
        let drafts = parser.parse(sms)
        let draft = try #require(drafts.first)
        #expect(drafts.count == 1)
        #expect(draft.channel == .station)
        #expect(draft.pickupCode == "4-2-1048")
        #expect(draft.trackingNumber.isEmpty)
        #expect(draft.stationLabel == "North Pickup Point")
    }

    @Test("Handles concatenated single-line SMS blocks, bracketed codes, and temporal phrases")
    func parsesConcatenatedAndTrickySMSForms() throws {
        let concatenated = "【菜鸟驿站】请在3天内到North Pickup Point取件，取件码【4-2-1048】。【多多驿站】您的包裹已到达Demo Station B，取件码(12-3-0000)。"
        let drafts = parser.parse(concatenated)
        #expect(drafts.count == 2)
        #expect(drafts[0].channel == .station)
        #expect(drafts[0].pickupCode == "4-2-1048")
        #expect(drafts[0].stationLabel == "North Pickup Point")
        #expect(drafts[1].channel == .station)
        #expect(drafts[1].pickupCode == "12-3-0000")
        #expect(drafts[1].stationLabel == "Demo Station B")

        let twoWaybills = parser.parse("SF0000000000000, JD0000000000000")
        #expect(twoWaybills.count == 2)
        #expect(twoWaybills[0].channel == .sfExpress)
        #expect(twoWaybills[0].trackingNumber == "SF0000000000000")
        #expect(twoWaybills[1].channel == .jd)
        #expect(twoWaybills[1].trackingNumber == "JD0000000000000")

        let englishIsCode = try #require(parser.parse("Duoduo Station pickup code is 884210").first)
        #expect(englishIsCode.channel == .station)
        #expect(englishIsCode.pickupCode == "884210")

        #expect(parser.parse("Your verification code is 654321").isEmpty)
    }

    @Test("Does not leak first multi-line SMS channel or station into subsequent other-channel SMS")
    func doesNotLeakMultiLineTaggedSMSIntoNextSMS() {
        let withStation = """
        【多多驿站】您的包裹已到达Demo Station B
        取件码：12-3-0000
        【校园快递点】您的包裹已到达East Point，核销码C2-15-08
        """
        let drafts1 = parser.parse(withStation)
        #expect(drafts1.count == 2)
        #expect(drafts1[0].channel == .station)
        #expect(drafts1[0].stationLabel == "Demo Station B")
        #expect(drafts1[1].channel == .other)
        #expect(drafts1[1].pickupCode == "C2-15-08")
        #expect(drafts1[1].stationLabel == "East Point")

        let withoutStation = """
        【多多驿站】您的包裹已到达Demo Station B
        取件码：12-3-0000
        【校园快递点】核销码C2-15-08，请尽快取件。
        """
        let drafts2 = parser.parse(withoutStation)
        #expect(drafts2.count == 2)
        #expect(drafts2[1].channel == .other)
        #expect(drafts2[1].pickupCode == "C2-15-08")
        #expect(drafts2[1].stationLabel.isEmpty)
    }

    @Test("Preserves 12-digit labeled codes while masking 11-digit hyphenated mobile numbers")
    func preservesTwelveDigitCodeAndRejectsElevenDigitHyphenatedMobile() {
        let twelveDigit = parser.parse("【多多驿站】取件码：1380-0000-0000")
        #expect(twelveDigit.map(\.pickupCode) == ["1380-0000-0000"])

        let smsWithHyphenatedMobile = parser.parse("快递员138-0000-0000，取件码12-3-0000")
        #expect(smsWithHyphenatedMobile.map(\.pickupCode) == ["12-3-0000"])
    }

    @Test("Splits bare tracking and bare code lines symmetrically regardless of order")
    func splitsBareTrackingAndBareCodeSymmetrically() {
        let codeThenTracking = parser.parse("12-3-0000\nYT0000000000000")
        let trackingThenCode = parser.parse("YT0000000000000\n12-3-0000")

        #expect(codeThenTracking.count == 2)
        #expect(trackingThenCode.count == 2)
        #expect(trackingThenCode[0].isTrackingOnly)
        #expect(trackingThenCode[0].trackingNumber == "YT0000000000000")
        #expect(trackingThenCode[1].pickupCode == "12-3-0000")
        #expect(trackingThenCode[1].trackingNumber.isEmpty)
    }

    @Test("Keeps two station SMS with the same pickup code when tracking numbers differ")
    func keepsDistinctTrackingStationParcelsWithSamePickupCode() {
        let input = """
        【多多驿站】YT0000000000000已到达Demo Point A，取件码12-3-0000。

        【菜鸟驿站】JD0000000000000已到达Demo Point B，取件码12-3-0000。
        """
        let drafts = parser.parse(input)

        #expect(drafts.count == 2)
        #expect(drafts.map(\.channel) == [.station, .station])
        #expect(drafts.map(\.pickupCode) == ["12-3-0000", "12-3-0000"])
        #expect(drafts.map(\.trackingNumber) == ["YT0000000000000", "JD0000000000000"])
        #expect(drafts.map(\.stationLabel) == ["Demo Point A", "Demo Point B"])
    }

    @Test("Classifies branded smart lockers as locker while keeping branded stations as station")
    func classifiesBrandedSmartLockerAsLockerAndStationAsStation() throws {
        let cainiaoLocker = try #require(
            parser.parse("【快递通知】您的包裹已存入菜鸟智能柜，取件码12-3-0000。").first
        )
        #expect(cainiaoLocker.channel == .locker)
        #expect(cainiaoLocker.pickupCode == "12-3-0000")

        let guoguoHiveBox = try #require(
            parser.parse("【菜鸟裹裹】您的包裹已存入丰巢快递柜，取件码A03-8821。").first
        )
        #expect(guoguoHiveBox.channel == .locker)
        #expect(guoguoHiveBox.pickupCode == "A03-8821")

        let cainiaoStation = try #require(
            parser.parse("【菜鸟驿站】您的包裹已到North Pickup Point，取件码4-2-1048。").first
        )
        #expect(cainiaoStation.channel == .station)
        #expect(cainiaoStation.pickupCode == "4-2-1048")
    }

    @Test("Parses Taobao and JD order-detail screenshot OCR without masked-phone or price noise")
    func parsesEcommerceScreenshotOCRCleanly() throws {
        let taobaoOCR = """
        23:47
        已放入代收点
        距收货地1米
        中通快递 79000000000000 复制 打电话
        待取件 11-28 16:06
        快件已送达【代收点-Demo Duoduo Station，电话：13800000000】，取件地址：Demo Building 24...展开
        Demo Duoduo Station
        Demo Building 24
        取件码 26-4-0000 复制
        找人帮取
        查看更多物流明细
        送至 Demo Campus
        收件人 86-138****0000
        旗舰店 ¥18.91 ¥24.9
        """

        let taobaoDrafts = parser.parse(taobaoOCR)
        #expect(taobaoDrafts.count == 1)
        let taobao = try #require(taobaoDrafts.first)
        #expect(taobao.channel == .station)
        #expect(taobao.pickupCode == "26-4-0000")
        #expect(taobao.trackingNumber == "79000000000000")
        #expect(taobao.stationLabel == "Demo Duoduo Station")

        let jdOCR = """
        23:48
        请上门自提
        取件码：D1-0000 复制
        等待自提 导航
        自提码：D1-0000
        待取件
        Demo Campus Service Station · 您的订单在京东【Demo Campus Service Station】上架完成，请上门自提
        Demo Campus
        收件人 138****0000
        京东超市 到手¥ 10.89
        实付款 共减¥1.89 合计¥10.89
        订单编号 2690000000000000 复制
        """

        let jdDrafts = parser.parse(jdOCR)
        #expect(jdDrafts.count == 1)
        let jd = try #require(jdDrafts.first)
        #expect(jd.channel == .jd)
        #expect(jd.pickupCode == "D1-0000")
        #expect(jd.trackingNumber.isEmpty)
        #expect(jd.stationLabel == "Demo Campus Service Station")
    }

    @Test("Parses temporary storage codes, lai-qu/zi-qu phrasing, and Yishoufa station brand")
    func parsesTemporaryStorageAndLaiQuSMS() throws {
        let tuxiTemp = try #require(
            parser.parse("【兔喜生活】您有快递已暂存Sample Store，暂存码11-2-3456，有问题联系13800000000").first
        )
        #expect(tuxiTemp.channel == .station)
        #expect(tuxiTemp.pickupCode == "11-2-3456")
        #expect(tuxiTemp.stationLabel == "Sample Store")

        let laiQu = try #require(
            parser.parse("【兔喜生活】您的中国邮政包裹已到Sample Station，凭080400来取，有问题联系13800000000").first
        )
        #expect(laiQu.channel == .station)
        #expect(laiQu.pickupCode == "080400")
        #expect(laiQu.stationLabel == "Sample Station")

        let ziQu = try #require(
            parser.parse("【妈妈驿站】您的包裹已到East Store，凭884210自取。").first
        )
        #expect(ziQu.channel == .station)
        #expect(ziQu.pickupCode == "884210")
        #expect(ziQu.stationLabel == "East Store")

        let yishoufa = try #require(
            parser.parse("【驿收发】您的包裹已暂存North Store，暂存码884210。").first
        )
        #expect(yishoufa.channel == .station)
        #expect(yishoufa.pickupCode == "884210")
        #expect(yishoufa.stationLabel == "North Store")
    }
}
