//
//  MediaListViewController.swift
//  MediaHTTPCacheDemo
//
//  Swift version of SGMediaViewController: plays media through the proxy.
//

import UIKit
import MediaHTTPCache

final class MediaListViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let items = MediaItem.items

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Media"
        view.backgroundColor = .systemBackground

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }
}

extension MediaListViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var configuration = cell.defaultContentConfiguration()
        configuration.text = items[indexPath.row].title
        configuration.secondaryText = items[indexPath.row].url.absoluteString
        cell.contentConfiguration = configuration
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = items[indexPath.row]
        // AirPlay needs the proxy reachable from the LAN.
        let url = item.title.contains("AirPlay")
            ? MediaHTTPCache.proxyURL(for: item.url, bindToLocalhost: false)
            : MediaHTTPCache.proxyURL(for: item.url)
        let player = PlayerViewController(url: url)
        present(player, animated: true)
    }
}
