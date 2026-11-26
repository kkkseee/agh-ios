import Foundation

struct TrackerInfo {
    let name: String
    let category: String
    let source: String
}

enum TrackerLookup {
    private static let rules: [(suffix: String, name: String, category: String)] = [
        ("events.data.microsoft.com", "Microsoft Services", "Misc"),
        ("telemetry.microsoft.com", "Microsoft Services", "Misc"),
        ("vortex.data.microsoft.com", "Microsoft Services", "Misc"),
        ("clarity.ms", "Microsoft Clarity", "Site Analytics"),
        ("bing.com", "Microsoft Bing", "Advertising"),
        ("xp.apple.com", "Apple Metrics", "Site Analytics"),
        ("metrics.icloud.com", "Apple Metrics", "Site Analytics"),
        ("metrics.apple.com", "Apple Metrics", "Site Analytics"),
        ("iadsdk.apple.com", "Apple iAd", "Advertising"),
        ("google-analytics.com", "Google Analytics", "Site Analytics"),
        ("googletagmanager.com", "Google Tag Manager", "Site Analytics"),
        ("doubleclick.net", "DoubleClick", "Advertising"),
        ("googlesyndication.com", "Google AdSense", "Advertising"),
        ("googleadservices.com", "Google Ads", "Advertising"),
        ("app-measurement.com", "Google Firebase Analytics", "Site Analytics"),
        ("crashlytics.com", "Firebase Crashlytics", "Site Analytics"),
        ("mc.yandex.ru", "Yandex.Metrica", "Site Analytics"),
        ("metrika.yandex.ru", "Yandex.Metrica", "Site Analytics"),
        ("yandexadexchange.net", "Yandex Advertising", "Advertising"),
        ("ads.vk.com", "VK Ads", "Advertising"),
        ("top-fwz1.mail.ru", "VK / Mail.ru Counter", "Site Analytics"),
        ("facebook.net", "Facebook", "Social Media"),
        ("connect.facebook.net", "Facebook", "Social Media"),
        ("graph.facebook.com", "Facebook", "Social Media"),
        ("byteoversea.com", "ByteDance / TikTok", "Site Analytics"),
        ("tiktokv.com", "TikTok Analytics", "Site Analytics"),
        ("appsflyer.com", "AppsFlyer", "Advertising"),
        ("adjust.com", "Adjust", "Site Analytics"),
        ("amplitude.com", "Amplitude", "Site Analytics"),
        ("mixpanel.com", "Mixpanel", "Site Analytics"),
        ("segment.io", "Segment", "Site Analytics"),
        ("segment.com", "Segment", "Site Analytics"),
        ("sentry.io", "Sentry", "Site Analytics"),
        ("applovin.com", "AppLovin", "Advertising"),
        ("unityads.unity3d.com", "Unity Ads", "Advertising"),
        ("criteo.com", "Criteo", "Advertising"),
        ("onesignal.com", "OneSignal", "Customer Interaction"),
        ("branch.io", "Branch.io", "Site Analytics"),
        ("hotjar.com", "Hotjar", "Site Analytics"),
        ("scorecardresearch.com", "ScorecardResearch", "Site Analytics"),
        ("amazon-adsystem.com", "Amazon Advertising", "Advertising"),
        ("adobedtm.com", "Adobe Analytics", "Site Analytics"),
        ("omtrdc.net", "Adobe Analytics", "Site Analytics"),
    ]

    static func find(_ domain: String) -> TrackerInfo? {
        let host = domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        for r in rules {
            if host == r.suffix || host.hasSuffix("." + r.suffix) {
                return TrackerInfo(name: r.name, category: r.category, source: "Whotracks.me")
            }
        }
        return nil
    }
}
