//
//  MainPageController.swift
//  seniorhigh
//
//  Created by 楊宗翰 on 2019/8/12.
//  Copyright © 2019 楊宗翰. All rights reserved.
//

import UIKit
import GoogleMobileAds
import AdSupport

class MainPageController: UITabBarController {
    
    override func viewDidLoad() {
        super.viewDidLoad()
        MobileAds.shared.requestConfiguration.testDeviceIdentifiers = Config.Application.adTestDevices;
        if #available(iOS 26.0, *) {
            // Shows through the Liquid Glass tab bar; the gradient's near-black bottom looked like a black bar.
            view.backgroundColor = Theme.backgroundTop
        } else {
            view.backgroundColor = .clear
            Theme.addGradientBackground(to: view)
        }
        configureTabBar()
        addPlacementTab()
        setStatusBarBackgroundColor(Theme.backgroundTop)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    private func configureTabBar() {
        if #available(iOS 26.0, *) {
            // Liquid Glass: the storyboard's opaque black bar style blocks the glass, so undo it
            // and skip the pre-iOS 26 rounded/shadowed styling below.
            tabBar.barStyle = .default
            tabBar.isTranslucent = true
            return
        }
        tabBar.layer.cornerRadius = 24
        tabBar.layer.masksToBounds = false
        tabBar.layer.shadowColor = Theme.shadowColor
        tabBar.layer.shadowOpacity = 0.4
        tabBar.layer.shadowOffset = CGSize(width: 0, height: -4)
        tabBar.layer.shadowRadius = 18
        tabBar.itemPositioning = .automatic
    }

    /// 落點分析 tab (學測 / 分科), inserted right after the 學測 tab.
    private func addPlacementTab() {
        let placement = PlacementController()
        placement.tabBarItem = UITabBarItem(title: "落點", image: UIImage(systemName: "scope"), tag: 100)
        var controllers = viewControllers ?? []
        controllers.insert(placement, at: min(2, controllers.count))
        setViewControllers(controllers, animated: false)
    }

    func setStatusBarBackgroundColor(_ color: UIColor) {
        if let statusBarFrame = view.window?.windowScene?.statusBarManager?.statusBarFrame {
            let statusBarView = UIView(frame: statusBarFrame)
            statusBarView.backgroundColor = color
            view.addSubview(statusBarView)
        } else {
            // fallback for earlier stage when window is not available
            if let statusBarFrame = UIApplication.shared.statusBarFrame as CGRect? {
                let statusBarView = UIView(frame: statusBarFrame)
                statusBarView.backgroundColor = color
                view.addSubview(statusBarView)
            }
        }
    }
}
