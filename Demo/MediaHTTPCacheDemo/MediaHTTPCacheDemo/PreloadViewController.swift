//
//  PreloadViewController.swift
//  MediaHTTPCacheDemo
//
//  Swift version of SGPreloadViewController: sequential preloading with
//  DataLoader, mirroring the KTV/秒播 use case.
//

import UIKit
import MediaHTTPCache

final class PreloadViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private var loaders: [DataLoader] = []
    private let items = MediaItem.items

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Preload"
        view.backgroundColor = .systemBackground

        tableView.dataSource = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        var loaders: [DataLoader] = []
        for item in items {
            guard !item.url.absoluteString.contains(".m3u") else {
                print("HLS files are not preloaded with DataLoader : \(item.url)")
                continue
            }
            // Set a preload length if needed, e.g. ["Range": "bytes=0-1023"].
            let request = DataRequest(url: item.url, headers: [:])
            guard let loader = MediaHTTPCache.cacheLoader(for: request) else { continue }
            loader.object = item.title
            loader.onProgressChanged = { [weak self] _, _ in
                DispatchQueue.main.async { self?.tableView.reloadData() }
            }
            loader.onFinish = { [weak self] finishedLoader in
                self?.prepareNext(after: finishedLoader)
            }
            loader.onFailed = { [weak self] failedLoader, error in
                print("Preload failed : \(failedLoader.request.url), \(error)")
                self?.prepareNext(after: failedLoader)
            }
            loaders.append(loader)
        }
        self.loaders = loaders
        loaders.first?.prepare()
    }

    private func prepareNext(after loader: DataLoader) {
        DispatchQueue.main.async {
            guard let index = self.loaders.firstIndex(where: { $0 === loader }) else { return }
            let next = index + 1
            if next < self.loaders.count {
                self.loaders[next].prepare()
            }
            self.tableView.reloadData()
        }
    }
}

extension PreloadViewController: UITableViewDataSource {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        loaders.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        let loader = loaders[indexPath.row]
        var configuration = cell.defaultContentConfiguration()
        configuration.text = loader.object as? String ?? loader.request.url.absoluteString
        configuration.secondaryText = String(format: "%.1f %%", loader.progress * 100)
        cell.contentConfiguration = configuration
        return cell
    }
}
