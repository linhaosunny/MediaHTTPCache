//
//  AppDelegate.swift
//  MediaHTTPCacheDemo
//
//  Swift version of the KTVHTTPCacheDemo AppDelegate.
//

import UIKit
import MediaHTTPCache

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    override init() {
        super.init()
        print("[launch-probe] AppDelegate.init \(Date())")
    }

    func application(_ application: UIApplication,
                     willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        print("[launch-probe] willFinishLaunching \(Date())")
        return true
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        print("[launch-probe] didFinishLaunching \(Date())")
        setupHTTPCache()

        window = UIWindow(frame: UIScreen.main.bounds)
        let tabBarController = UITabBarController()
        let tabs: [(title: String, icon: String, controller: UIViewController)] = [
            ("Media", "play.circle", MediaListViewController()),
            ("Preload", "arrow.down.circle", PreloadViewController()),
            ("Cache", "externaldrive", CacheListViewController()),
        ]
        tabBarController.viewControllers = tabs.map { tab in
            let controller = UINavigationController(rootViewController: tab.controller)
            controller.tabBarItem.title = tab.title
            controller.tabBarItem.image = UIImage(systemName: tab.icon)
            return controller
        }
        window?.rootViewController = tabBarController
        window?.makeKeyAndVisible()
        return true
    }

    private func setupHTTPCache() {
        MediaHTTPCache.logSetConsoleEnabled(true)
        // Non-blocking: never stall app launch on the main thread.
        MediaHTTPCache.proxyStart { error in
            if let error {
                print("Proxy Start Failure, \(error)")
            } else {
                print("Proxy Start Success")
            }
        }
        // Drop volatile query parameters here so unstable URLs share one cache.
        MediaHTTPCache.encodeSetURLConverter { url in
            print("URL Filter received URL : \(url)")
            return url
        }
        MediaHTTPCache.downloadSetUnacceptableContentTypeHandler { url, contentType in
            print("Unsupported Content-Type Filter received URL : \(url), \(contentType)")
            return false
        }
    }
}
