//
//  AdManager.swift
//  seniorhigh
//
//  Created by 楊宗翰 on 2019/8/20.
//  Copyright © 2019 楊宗翰. All rights reserved.
//

import Foundation
import UIKit
import GoogleMobileAds

class AdManager {

    /// Hybrid banner: with probability `Config.Application.affiliateBannerRatio` shows a
    /// Trip.com affiliate promo, otherwise an AdMob banner. `placement` is used for tracking (trip_sub1).
    static func addBottomBanner(to view: UIView, viewController: UIViewController, placement: String) {
        TripPromoFeed.refreshIfNeeded()
        if Double.random(in: 0..<1) < Config.Application.affiliateBannerRatio {
            let banner = AffiliateBannerView(promo: TripComAffiliate.randomPromo(), placement: placement)
            addBottomAffiliateBanner(view: view, banner: banner)
        } else {
            let bannerView = buildBannerView(viewController: viewController)
            addBottomBannerViewToView(view: view, bannerView: bannerView)
        }
    }

    static func buildBannerView(viewController: UIViewController) -> BannerView {
        var bannerView: BannerView
        bannerView = BannerView(adSize: AdSizeBanner)
        bannerView.adUnitID = Config.Application.mainBannerAdId
        bannerView.rootViewController = viewController
        bannerView.load(Request())
        return bannerView
    }

    static func addBottomBannerViewToView(view: UIView, bannerView: BannerView) {
        bannerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bannerView)
        view.addConstraints(
            [NSLayoutConstraint(item: bannerView,
                                attribute: .bottom,
                                relatedBy: .equal,
                                toItem: view.safeAreaLayoutGuide,
                                attribute: .bottom,
                                multiplier: 1,
                                constant: 0),
             NSLayoutConstraint(item: bannerView,
                                attribute: .centerX,
                                relatedBy: .equal,
                                toItem: view,
                                attribute: .centerX,
                                multiplier: 1,
                                constant: 0)
            ])
    }

    private static func addBottomAffiliateBanner(view: UIView, banner: AffiliateBannerView) {
        banner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(banner)
        let width = banner.widthAnchor.constraint(equalToConstant: 400)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            banner.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            banner.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 12),
            width,
            banner.heightAnchor.constraint(equalToConstant: 50),
        ])
    }
}

// MARK: - Trip.com affiliate
// Static fallback promos; keep in sync with seniorhigh-android/.../utility/TripComAffiliate.java

struct TripComPromo {
    let id: String
    let emoji: String
    let title: String
    let subtitle: String
    let url: String
    /// Remote campaign image (2:1); nil shows the emoji instead.
    var imageURL: URL? = nil
}

/// Remote Trip.com campaign feed (seniorhigh-web/public/trip-promos.json, see TRIP_PROMOS.md).
/// Fallback rules: fetch failure -> last cached feed; feed whose updatedAt is older than
/// `tripPromosMaxAgeDays` -> ignored; campaigns before start / after end -> skipped;
/// nothing usable -> static `TripComAffiliate.promos`.
enum TripPromoFeed {

    private static let cacheKey = "tripPromoFeedJSON"
    private static var didRefresh = false

    private struct Feed: Decodable {
        let updatedAt: String
        let campaigns: [Campaign]
    }

    private struct Campaign: Decodable {
        let id: String
        let title: String
        let subtitle: String?
        let image: String?
        let url: String
        let start: String?
        let end: String
    }

    /// Refreshes the cached feed in the background, once per launch.
    static func refreshIfNeeded() {
        guard !didRefresh, let url = URL(string: Config.Application.tripPromosURL) else { return }
        didRefresh = true
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "GET"
        URLSession.shared.dataTask(with: request) { data, response, _ in
            guard let data = data,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  (try? JSONDecoder().decode(Feed.self, from: data)) != nil else { return }
            UserDefaults.standard.set(data, forKey: cacheKey)
        }.resume()
    }

    static func activeCampaigns(now: Date = Date()) -> [TripComPromo] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return [] }
        return parse(data, now: now)
    }

    static func parse(_ data: Data, now: Date) -> [TripComPromo] {
        guard let feed = try? JSONDecoder().decode(Feed.self, from: data),
              let updatedAt = dateFormatter.date(from: feed.updatedAt) else { return [] }
        let ageDays = now.timeIntervalSince(updatedAt) / 86400
        if ageDays > Double(Config.Application.tripPromosMaxAgeDays) { return [] }

        // yyyy-MM-dd compares correctly as strings; end date is inclusive.
        let today = dateFormatter.string(from: now)
        return feed.campaigns.compactMap { c in
            guard !c.id.isEmpty, !c.title.isEmpty, c.url.hasPrefix("https://"),
                  dateFormatter.date(from: c.end) != nil, today <= c.end else { return nil }
            if let start = c.start, !start.isEmpty, today < start { return nil }
            let image = c.image.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil }
            return TripComPromo(id: c.id, emoji: "🎁", title: c.title, subtitle: c.subtitle ?? "",
                                url: c.url, imageURL: image)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Taipei")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

enum TripComAffiliate {

    static let promos: [TripComPromo] = [
        TripComPromo(id: "flight_tyo", emoji: "✈️", title: "東京機票特價", subtitle: "台北飛東京特價機票・即時比價",
                     url: "https://tw.trip.com/flights/taipei-to-tokyo/airfares-tpe-tyo/"),
        TripComPromo(id: "flight_osa", emoji: "✈️", title: "大阪機票優惠", subtitle: "台北飛大阪機票優惠・即時比價",
                     url: "https://tw.trip.com/flights/taipei-to-osaka/airfares-tpe-osa/"),
        TripComPromo(id: "flight_sel", emoji: "✈️", title: "首爾機票特價", subtitle: "台北飛首爾特價機票",
                     url: "https://tw.trip.com/flights/taipei-to-seoul/airfares-tpe-sel/"),
        TripComPromo(id: "flight_bkk", emoji: "✈️", title: "曼谷機票優惠", subtitle: "台北飛曼谷機票優惠",
                     url: "https://tw.trip.com/flights/taipei-to-bangkok/airfares-tpe-bkk/"),
        TripComPromo(id: "flight_oka", emoji: "✈️", title: "沖繩機票優惠", subtitle: "台北飛沖繩那霸機票優惠",
                     url: "https://tw.trip.com/flights/taipei-to-okinawa/airfares-tpe-oka/"),
        TripComPromo(id: "hotel_tyo", emoji: "🏨", title: "東京住哪好？", subtitle: "新宿、上野、淺草熱門飯店推薦",
                     url: "https://tw.trip.com/hotels/tokyo-hotels-list-228/"),
        TripComPromo(id: "hotel_osa", emoji: "🏨", title: "大阪住宿推薦", subtitle: "難波、心齋橋、梅田飯店一次看",
                     url: "https://tw.trip.com/hotels/osaka-hotels-list-219/"),
        TripComPromo(id: "hotel_sel", emoji: "🏨", title: "首爾住宿推薦", subtitle: "精選首爾飯店・平價好評",
                     url: "https://tw.trip.com/hotels/seoul-hotels-list-274/"),
        TripComPromo(id: "hotel_bkk", emoji: "🏨", title: "曼谷住宿推薦", subtitle: "暹羅、素坤逸熱門飯店",
                     url: "https://tw.trip.com/hotels/bangkok-hotels-list-359/"),
        TripComPromo(id: "deals", emoji: "🎁", title: "Trip.com 本月優惠碼", subtitle: "機票、飯店折扣活動整理",
                     url: "https://tw.trip.com/sale/deals/"),
    ]

    /// Half the time a live Trip.com campaign (when the feed has valid ones), otherwise a built-in
    /// flight / hotel promo, so users often land directly on a bookable route or hotel list.
    static func randomPromo() -> TripComPromo {
        let live = TripPromoFeed.activeCampaigns()
        let pool = (live.isEmpty || Bool.random()) ? promos : live
        return pool.randomElement()!
    }

    /// Appends affiliate params. trip_sub1 = "seniorhigh_ios_{placement}_{promoId}" for per-slot reporting.
    static func wrap(_ urlString: String, placement: String, promoId: String) -> URL? {
        guard var components = URLComponents(string: urlString) else { return nil }
        let affiliateKeys: Set<String> = ["Allianceid", "SID", "trip_sub1", "trip_sub3"]
        var items = (components.queryItems ?? []).filter { !affiliateKeys.contains($0.name) }
        items.append(URLQueryItem(name: "Allianceid", value: Config.Application.tripComAllianceId))
        items.append(URLQueryItem(name: "SID", value: Config.Application.tripComSID))
        items.append(URLQueryItem(name: "trip_sub1", value: "seniorhigh_ios_\(placement)_\(promoId)"))
        items.append(URLQueryItem(name: "trip_sub3", value: Config.Application.tripComSub3))
        components.queryItems = items
        return components.url
    }
}

/// 50pt banner that takes the AdMob banner slot and opens a Trip.com affiliate link.
final class AffiliateBannerView: UIControl {

    private let url: URL?

    init(promo: TripComPromo, placement: String) {
        url = TripComAffiliate.wrap(promo.url, placement: placement, promoId: promo.id)
        super.init(frame: .zero)

        backgroundColor = Theme.cardBackground
        layer.cornerRadius = 12
        layer.borderWidth = 1
        layer.borderColor = Theme.accent.withAlphaComponent(0.35).cgColor
        isAccessibilityElement = true
        accessibilityTraits = .link
        accessibilityLabel = "\(promo.title)，\(promo.subtitle)"

        let icon: UIView
        if let imageURL = promo.imageURL {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 6
            imageView.backgroundColor = UIColor.white.withAlphaComponent(0.06)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                imageView.widthAnchor.constraint(equalToConstant: 68),
                imageView.heightAnchor.constraint(equalToConstant: 34),
            ])
            AffiliateBannerView.loadImage(imageURL, into: imageView)
            icon = imageView
        } else {
            let label = UILabel()
            label.text = promo.emoji
            label.font = .systemFont(ofSize: 22)
            label.setContentHuggingPriority(.required, for: .horizontal)
            icon = label
        }

        let title = UILabel()
        title.text = promo.title
        title.font = .boldSystemFont(ofSize: 14)
        title.textColor = .white

        let subtitle = UILabel()
        subtitle.text = "\(promo.subtitle)・Trip.com"
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = Theme.mutedText

        let texts = UIStackView(arrangedSubviews: [title, subtitle])
        texts.axis = .vertical
        texts.spacing = 1

        let cta = PaddedLabel()
        cta.text = "看優惠 ›"
        cta.font = .boldSystemFont(ofSize: 12)
        cta.textColor = .white
        cta.backgroundColor = Theme.accent
        cta.layer.cornerRadius = 13
        cta.layer.masksToBounds = true
        cta.setContentHuggingPriority(.required, for: .horizontal)
        cta.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [icon, texts, cta])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        addTarget(self, action: #selector(open), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1.0 }
    }

    private static let imageCache = NSCache<NSURL, UIImage>()

    /// Loads the campaign image; on failure the placeholder background stays.
    private static func loadImage(_ url: URL, into imageView: UIImageView) {
        if let cached = imageCache.object(forKey: url as NSURL) {
            imageView.image = cached
            return
        }
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 5)) { data, _, _ in
            guard let data = data, let image = UIImage(data: data) else { return }
            imageCache.setObject(image, forKey: url as NSURL)
            DispatchQueue.main.async { imageView.image = image }
        }.resume()
    }

    @objc private func open() {
        guard let url = url else { return }
        UIApplication.shared.open(url)
    }
}

private final class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right,
                      height: size.height + insets.top + insets.bottom)
    }
}
