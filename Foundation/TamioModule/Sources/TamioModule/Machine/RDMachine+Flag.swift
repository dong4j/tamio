//
//  RDMachine+Flag.swift
//  TamioModule
//
//  Automatic and manual country/region detection for server cards, sidebars,
//  and the Fleet Overview 3D Globe / Map.
//

import Foundation

private final class RegionDetectionCache: @unchecked Sendable {
    static let shared = RegionDetectionCache()

    private let lock = NSLock()
    private var labelCache: [String: String?] = [:]
    private var hostCache: [String: String?] = [:]
    private let limit = 512

    func label(_ key: String, compute: () -> String?) -> String? {
        lock.lock()
        if let hit = labelCache[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let value = compute()
        lock.lock()
        if labelCache.count >= limit {
            labelCache.removeAll(keepingCapacity: true)
        }
        labelCache[key] = value
        lock.unlock()
        return value
    }

    func host(_ key: String, compute: () -> String?) -> String? {
        lock.lock()
        if let hit = hostCache[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let value = compute()
        lock.lock()
        if hostCache.count >= limit {
            hostCache.removeAll(keepingCapacity: true)
        }
        hostCache[key] = value
        lock.unlock()
        return value
    }
}

public extension RDMachine {
    /// Explicit or GeoIP-resolved ISO 3166-1 alpha-2 region code saved on this server
    /// (e.g. "JP", "HK", "SG", "MY", "US"). Syncs via `attachment` automatically.
    var regionCode: String? {
        get {
            guard let raw = attachment["region.code"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else { return nil }
            return Self.normalizedISO2(raw)
        }
        set {
            if let raw = newValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               let normalized = Self.normalizedISO2(raw)
            {
                attachment["region.code"] = normalized
            } else {
                attachment["region.code"] = nil
            }
        }
    }

    /// Best-effort ISO 3166-1 alpha-2 region code for this server, checking:
    /// 1. Stored `regionCode` (manual choice or IP geolocation)
    /// 2. Server `name` (2-letter ISO, 3-letter ISO/IATA codes like HKG/SGP/NRT, country/city names, CJK names)
    /// 3. `remoteAddress` hostname clues (subdomain prefixes like `jp1.example.com` or ccTLDs like `.jp`/`.hk`)
    /// 4. `group` and `tags`
    var detectedRegionCode: String? {
        if let explicit = regionCode { return explicit }
        if let fromName = Self.regionCode(in: name) { return fromName }
        if let fromHost = Self.regionCode(inHost: remoteAddress) { return fromHost }
        if let fromGroup = Self.regionCode(in: group) { return fromGroup }
        for tag in tags {
            if let fromTag = Self.regionCode(in: tag) { return fromTag }
        }
        return nil
    }

    /// The country flag emoji for this server, if its region is known or inferred.
    var countryFlag: String? {
        detectedRegionCode.flatMap(Self.flag(for:))
    }

    /// Infers a country flag emoji from a free-form server label:
    /// supports leading/uppercase 2-letter ISO codes ("JP1", "us-sjc", "edge-HK-02"),
    /// 3-letter ISO & datacenter/IATA codes ("HKG", "SGP", "NRT", "LAX", "FRA"),
    /// and English / CJK country or major city names ("Malaysia1", "Tokyo", "香港", "新加坡").
    static func countryFlag(in label: String) -> String? {
        regionCode(in: label).flatMap(flag(for:))
    }

    /// Infers an ISO 3166-1 alpha-2 region code from a server label, group, or tag.
    static func regionCode(in label: String) -> String? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return RegionDetectionCache.shared.label(trimmed) {
            computeRegionCode(in: trimmed)
        }
    }

    private static func computeRegionCode(in trimmed: String) -> String? {

        // 1. Existing flag emoji embedded directly in the label
        if let embedded = extractRegionCodeFromFlagEmoji(in: trimmed) {
            return embedded
        }

        // Split into alphabetic runs (separates "Malaysia1" -> ["Malaysia"], "HKG-02" -> ["HKG"], "JP1" -> ["JP"])
        let words = trimmed
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)

        // 2. Leading 2-letter ISO code in any case ("JP1", "us-sjc", "uk_london"),
        //    excluding common short English words that are rarely standalone country prefixes.
        if let first = words.first, first.count == 2,
           let code = normalizedISO2(first),
           !ambiguousLowercaseTwoLetterWords.contains(first.lowercased()) || first == first.uppercased()
        {
            return code
        }

        // 3. Uppercase 2-letter ISO code anywhere ("Docker DE Frankfurt", "edge-HK-02")
        for word in words.dropFirst() where word.count == 2 && word == word.uppercased() {
            if let code = normalizedISO2(word) {
                return code
            }
        }

        // 4. Exact token match for 3-letter ISO alpha-3, IATA datacenter/airport codes,
        //    and single-word English country/city names ("HKG", "Malaysia", "Singapore", "Tokyo", "Frankfurt").
        for word in words {
            let lower = word.lowercased()
            if word == word.uppercased(), let upperMapped = uppercaseOnlyTokenMap[word] {
                return upperMapped
            }
            if let mapped = exactTokenMap[lower] {
                return mapped
            }
        }

        // 5. Multi-word English & CJK country/city substrings ("Hong Kong", "Los Angeles", "香港", "马来西亚", "新加坡")
        let lower = trimmed.lowercased()
        for (needle, code) in substringMap {
            if lower.contains(needle) {
                return code
            }
        }

        return nil
    }

    /// Infers a region code from a hostname such as `jp1.example.com`, `hk-edge.vps.io`, or `box.co.uk`.
    static func regionCode(inHost host: String) -> String? {
        let cleaned = host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty,
              !cleaned.contains(":"), // IPv6 literal
              !cleaned.allSatisfy({ $0.isNumber || $0 == "." }) // IPv4 literal
        else { return nil }
        return RegionDetectionCache.shared.host(cleaned) {
            computeRegionCode(inHost: cleaned)
        }
    }

    private static func computeRegionCode(inHost cleaned: String) -> String? {

        let labels = cleaned.split(separator: ".").map(String.init)
        guard !labels.isEmpty else { return nil }

        // Check leading subdomain labels (e.g. "jp1", "hk-02", "sgp", "tokyo", "fra1")
        if labels.count >= 2 {
            let leading = labels[0]
            if let code = regionCode(in: leading) {
                return code
            }
        }

        // Check meaningful country-code TLD (skip generic commercial TLDs like .io, .ai, .co, .me, .tv, .cc, .sh, .to, .gg, .ly)
        if let tld = labels.last, tld.count == 2,
           !genericCommercialTLDs.contains(tld),
           let code = normalizedISO2(tld)
        {
            return code
        }

        return nil
    }

    /// The regional-indicator pair for an ISO 3166 alpha-2 code; "UK" maps to Great Britain ("GB").
    static func flag(for word: String) -> String? {
        guard let code = normalizedISO2(word) else { return nil }
        let scalars = code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 - 0x41 + $0.value) }
        guard scalars.count == 2 else { return nil }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Validates and normalizes an ISO 3166 alpha-2 code ("uk" -> "GB").
    static func normalizedISO2(_ word: String) -> String? {
        guard word.count == 2, word.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        var code = word.uppercased()
        if code == "UK" { code = "GB" }
        guard regionCodes.contains(code) else { return nil }
        return code
    }

    /// Common VPS datacenter region codes ordered for quick selection in the Server Editor picker.
    static let commonRegionCodes: [String] = [
        "JP", "HK", "SG", "MY", "TW", "KR", "CN",
        "US", "CA", "GB", "DE", "FR", "NL", "CH",
        "AU", "NZ", "IN", "AE", "FI", "SE", "NO",
        "PL", "IT", "ES", "IE", "RU", "TR", "VN",
        "TH", "ID", "PH", "BR", "MX", "ZA",
    ]

    private static func extractRegionCodeFromFlagEmoji(in text: String) -> String? {
        let scalars = Array(text.unicodeScalars)
        let base: UInt32 = 0x1F1E6
        guard scalars.count >= 2 else { return nil }
        for i in 0 ..< (scalars.count - 1) {
            let a = scalars[i].value
            let b = scalars[i + 1].value
            if a >= base, a < base + 26, b >= base, b < base + 26,
               let c1 = Unicode.Scalar(0x41 + (a - base)),
               let c2 = Unicode.Scalar(0x41 + (b - base))
            {
                let code = String([Character(c1), Character(c2)])
                if regionCodes.contains(code) { return code }
            }
        }
        return nil
    }

    private static let regionCodes: Set<String> = {
        if #available(macOS 13, iOS 16, *) {
            return Set(Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 && $0.allSatisfy(\.isLetter) })
        }
        return Set(Locale.isoRegionCodes)
    }()

    /// Lowercase 2-letter English words that frequently start non-geographic server names ("my-nas", "db-1", "do-app", "go-api").
    private static let ambiguousLowercaseTwoLetterWords: Set<String> = [
        "am", "as", "at", "be", "by", "do", "go", "id", "in", "is", "it",
        "la", "ma", "me", "my", "no", "re", "so", "to", "tv",
    ]

    /// ccTLDs heavily repurposed as generic tech domains rather than indicating server location.
    private static let genericCommercialTLDs: Set<String> = [
        "ai", "cc", "co", "fm", "gg", "im", "io", "is", "it", "la",
        "ly", "me", "ms", "nu", "sh", "so", "st", "tk", "to", "tv", "vc", "ws",
    ]

    /// 3-letter codes that collide with common lowercase English words ("can", "sin", "ice", "man", "sea", "per", "arm", "are", "ind")
    /// — only matched when written in ALL CAPS.
    private static let uppercaseOnlyTokenMap: [String: String] = [
        "CAN": "CN", "SIN": "SG", "SEA": "US", "ARE": "AE", "IND": "IN",
        "MAN": "GB", "PAR": "FR", "BER": "DE", "ARM": "AM", "PER": "AU",
        "EST": "EE", "FIN": "FI", "NOR": "NO", "POL": "PL", "SPA": "ES",
        "CHI": "US", "DAL": "US", "MIA": "US", "ATL": "US", "LAS": "US",
        "DEN": "US", "BOS": "US", "WAS": "US", "HOU": "US", "PHX": "US",
    ]

    private static let exactTokenMap: [String: String] = [
        // Asia-Pacific
        "jpn": "JP", "japan": "JP", "tokyo": "JP", "osaka": "JP", "nrt": "JP", "hnd": "JP", "kix": "JP", "tyo": "JP",
        "hkg": "HK", "hongkong": "HK",
        "sgp": "SG", "singapore": "SG",
        "mys": "MY", "malaysia": "MY", "kul": "MY", "kuala": "MY", "kualalumpur": "MY",
        "twn": "TW", "taiwan": "TW", "taipei": "TW", "tpe": "TW",
        "kor": "KR", "korea": "KR", "seoul": "KR", "icn": "KR", "chuncheon": "KR",
        "chn": "CN", "china": "CN", "beijing": "CN", "shanghai": "CN", "shenzhen": "CN", "guangzhou": "CN", "hangzhou": "CN", "pvg": "CN", "pek": "CN", "szx": "CN",
        "india": "IN", "mumbai": "IN", "bom": "IN", "blr": "IN", "bangalore": "IN", "delhi": "IN", "hyderabad": "IN",
        "aus": "AU", "australia": "AU", "sydney": "AU", "syd": "AU", "melbourne": "AU", "mel": "AU",
        "nzl": "NZ", "auckland": "NZ", "akl": "NZ",
        "vnm": "VN", "vietnam": "VN", "hanoi": "VN", "sgn": "VN",
        "tha": "TH", "thailand": "TH", "bangkok": "TH", "bkk": "TH",
        "idn": "ID", "indonesia": "ID", "jakarta": "ID", "cgk": "ID",
        "phl": "PH", "philippines": "PH", "manila": "PH", "mnl": "PH",
        // Americas
        "usa": "US", "america": "US", "sjc": "US", "lax": "US", "nyc": "US", "ewr": "US", "sfo": "US", "dfw": "US", "ord": "US", "iad": "US",
        "silicon": "US", "seattle": "US", "dallas": "US", "chicago": "US", "ashburn": "US", "miami": "US", "phoenix": "US", "oregon": "US", "virginia": "US", "california": "US", "fremont": "US", "newark": "US", "atlanta": "US", "losangeles": "US", "sanjose": "US", "sanfrancisco": "US", "newyork": "US",
        "canada": "CA", "toronto": "CA", "vancouver": "CA", "montreal": "CA", "yyz": "CA", "yvr": "CA", "yul": "CA",
        "bra": "BR", "brazil": "BR", "saopaulo": "BR", "gru": "BR",
        "mex": "MX", "mexico": "MX",
        // Europe & Middle East & Africa
        "gbr": "GB", "britain": "GB", "england": "GB", "london": "GB", "lhr": "GB", "lon": "GB", "manchester": "GB",
        "deu": "DE", "germany": "DE", "frankfurt": "DE", "fra": "DE", "berlin": "DE", "munich": "DE", "falkenstein": "DE", "nuremberg": "DE", "hetzner": "DE",
        "france": "FR", "paris": "FR", "cdg": "FR", "marseille": "FR",
        "nld": "NL", "netherlands": "NL", "holland": "NL", "amsterdam": "NL", "ams": "NL",
        "che": "CH", "switzerland": "CH", "zurich": "CH", "zrh": "CH",
        "swe": "SE", "sweden": "SE", "stockholm": "SE", "arn": "SE",
        "finland": "FI", "helsinki": "FI", "hel": "FI",
        "norway": "NO", "oslo": "NO",
        "poland": "PL", "warsaw": "PL", "waw": "PL",
        "ita": "IT", "italy": "IT", "milan": "IT", "mil": "IT",
        "esp": "ES", "spain": "ES", "madrid": "ES", "mad": "ES",
        "irl": "IE", "ireland": "IE", "dublin": "IE", "dub": "IE",
        "rus": "RU", "russia": "RU", "moscow": "RU", "svo": "RU", "mow": "RU",
        "tur": "TR", "turkey": "TR", "istanbul": "TR", "ist": "TR",
        "uae": "AE", "dubai": "AE", "dxb": "AE",
        "zaf": "ZA", "johannesburg": "ZA",
    ]

    private static let substringMap: [(String, String)] = [
        ("hong kong", "HK"), ("香港", "HK"),
        ("日本", "JP"), ("东京", "JP"), ("東京", "JP"), ("大阪", "JP"), ("埼玉", "JP"),
        ("新加坡", "SG"), ("狮城", "SG"), ("獅城", "SG"),
        ("马来西亚", "MY"), ("馬來西亞", "MY"), ("吉隆坡", "MY"), ("大马", "MY"),
        ("台湾", "TW"), ("台灣", "TW"), ("台北", "TW"), ("臺北", "TW"), ("彰化", "TW"),
        ("韩国", "KR"), ("韓國", "KR"), ("首尔", "KR"), ("首爾", "KR"), ("春川", "KR"),
        ("united states", "US"), ("los angeles", "US"), ("san jose", "US"), ("san francisco", "US"), ("new york", "US"), ("silicon valley", "US"),
        ("美国", "US"), ("美國", "US"), ("美西", "US"), ("美东", "US"), ("洛杉矶", "US"), ("洛杉磯", "US"), ("圣何塞", "US"), ("聖荷西", "US"), ("旧金山", "US"), ("西雅图", "US"), ("西雅圖", "US"), ("纽约", "US"), ("紐約", "US"), ("达拉斯", "US"), ("芝加哥", "US"), ("凤凰城", "US"),
        ("united kingdom", "GB"), ("英国", "GB"), ("英國", "GB"), ("伦敦", "GB"), ("倫敦", "GB"),
        ("德国", "DE"), ("德國", "DE"), ("法兰克福", "DE"), ("法蘭克福", "DE"), ("柏林", "DE"),
        ("法国", "FR"), ("法國", "FR"), ("巴黎", "FR"),
        ("荷兰", "NL"), ("荷蘭", "NL"), ("阿姆斯特丹", "NL"),
        ("加拿大", "CA"), ("多伦多", "CA"), ("多倫多", "CA"), ("温哥华", "CA"), ("溫哥華", "CA"),
        ("澳大利亚", "AU"), ("澳大利亞", "AU"), ("澳洲", "AU"), ("悉尼", "AU"), ("墨尔本", "AU"),
        ("新西兰", "NZ"), ("紐西蘭", "NZ"), ("奥克兰", "NZ"),
        ("俄罗斯", "RU"), ("俄羅斯", "RU"), ("莫斯科", "RU"),
        ("印度", "IN"), ("孟买", "IN"), ("孟買", "IN"),
        ("瑞士", "CH"), ("苏黎世", "CH"), ("蘇黎世", "CH"),
        ("芬兰", "FI"), ("芬蘭", "FI"), ("赫尔辛基", "FI"),
        ("瑞典", "SE"), ("挪威", "NO"), ("波兰", "PL"), ("波蘭", "PL"),
        ("意大利", "IT"), ("義大利", "IT"), ("西班牙", "ES"), ("爱尔兰", "IE"), ("愛爾蘭", "IE"),
        ("越南", "VN"), ("泰国", "TH"), ("泰國", "TH"), ("曼谷", "TH"), ("印尼", "ID"), ("菲律宾", "PH"), ("菲律賓", "PH"),
        ("巴西", "BR"), ("圣保罗", "BR"), ("迪拜", "AE"), ("杜拜", "AE"), ("土耳其", "TR"), ("南非", "ZA"),
        ("中国", "CN"), ("中國", "CN"), ("北京", "CN"), ("上海", "CN"), ("深圳", "CN"), ("广州", "CN"), ("廣州", "CN"), ("杭州", "CN"),
    ]
}
