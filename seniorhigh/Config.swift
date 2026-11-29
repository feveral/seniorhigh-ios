//
//  Config.swift
//  seniorhigh
//
//  Created by 楊宗翰 on 2019/8/10.
//  Copyright © 2019 楊宗翰. All rights reserved.
//

import Foundation


struct Config {
    static let Application = ApplicationConfig()
    static let Text = TextConfig()
}

struct TextConfig {
    let DESIGNATED = "Designated"
    let BASIC = "Basic"
    let UNIFY = "Unify"
}

struct ApplicationConfig {
    let apiURL = "http://seniorhigh.feveral.idv.tw/api/"
    let designatedFirstYear = "115"
    let designatedSecondYear = "114"
    let basicFirstYear = "115"
    let basicSecondYear = "114"
    let unifyFirstYear = "115"
    let unifySecondYear = "114"
    let gradeDBFileName = "grade_2026_1122"
    let userDBFileName = "user"
    let adTestDevices = ["12480dc4f1ac79cd7d05e5b453367555"]
    let mainBannerAdId = "ca-app-pub-7439674685628581/4529433104"
    let interstitialAdId = "ca-app-pub-7439674685628581/4580144816"
    let isInteritialAdEnable = false
    // Hybrid banner: probability (0.0 ~ 1.0) that a banner slot shows a Trip.com
    // affiliate promo instead of AdMob. Raise toward 1.0 to phase AdMob out.
    let affiliateBannerRatio = 1.0
    // Trip.com affiliate tracking params (seniorhigh SID).
    let tripComAllianceId = "8077147"
    let tripComSID = "337271999"
    let tripComSub3 = "D21678421"
    // Live Trip.com campaigns (see seniorhigh-web/TRIP_PROMOS.md). A feed whose updatedAt is
    // older than this is ignored and the static promos are shown instead.
    let tripPromosURL = "https://seniorhigh.memery.app/trip-promos.json"
    let tripPromosMaxAgeDays = 45
}
