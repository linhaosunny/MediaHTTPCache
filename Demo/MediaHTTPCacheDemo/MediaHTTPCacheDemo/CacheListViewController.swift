//
//  CacheListViewController.swift
//  MediaHTTPCacheDemo
//
//  Swift version of SGCacheViewController: visualize cached zones per URL.
//

import UIKit
import MediaHTTPCache

final class CacheListViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private var items: [CacheItem] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Cache"
        view.backgroundColor = .systemBackground

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Delete All", style: .plain,
            target: self, action: #selector(deleteAll))

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "zone")
        tableView.rowHeight = 44
        tableView.sectionHeaderHeight = 96
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    private func refresh() {
        items = MediaHTTPCache.cacheAllCacheItems()
        tableView.reloadData()
    }

    @objc private func deleteAll() {
        MediaHTTPCache.cacheDeleteAllCaches()
        refresh()
    }

    @objc private func deleteItem(_ sender: UIButton) {
        let section = sender.tag
        guard section < items.count else { return }
        MediaHTTPCache.cacheDeleteCache(for: items[section].url)
        refresh()
    }
}

extension CacheListViewController: UITableViewDataSource, UITableViewDelegate {

    func numberOfSections(in tableView: UITableView) -> Int {
        max(items.count, 1)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.isEmpty ? 1 : items[section].zones.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        nil
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard !items.isEmpty else { return nil }
        return CacheItemHeaderView(item: items[section], tag: section, onDelete: #selector(deleteItem(_:)), target: self)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "zone", for: indexPath)
        var configuration = cell.defaultContentConfiguration()
        if items.isEmpty {
            configuration.text = "No cache yet - play or preload something first."
            configuration.secondaryText = nil
        } else {
            let zone = items[indexPath.section].zones[indexPath.row]
            configuration.text = "offset \(zone.offset)"
            configuration.secondaryText = "length \(zone.length)"
        }
        cell.contentConfiguration = configuration
        return cell
    }
}

/// Header showing one cache item: URL, lengths, zone bar and delete button.
final class CacheItemHeaderView: UIView {

    init(item: CacheItem, tag: Int, onDelete selector: Selector, target: Any) {
        super.init(frame: .zero)
        backgroundColor = .secondarySystemBackground

        let titleLabel = UILabel()
        titleLabel.text = item.url.absoluteString
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.numberOfLines = 2
        titleLabel.textColor = .label

        let detailLabel = UILabel()
        detailLabel.text = "total \(ByteCountFormatter.string(fromByteCount: item.totalLength, countStyle: .file)) · cached \(ByteCountFormatter.string(fromByteCount: item.cacheLength, countStyle: .file)) · zones \(item.zones.count)"
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabel

        // Simple proportional visualization of the cached zones.
        let zoneBar = UIView()
        zoneBar.backgroundColor = .systemFill
        zoneBar.layer.cornerRadius = 3
        for zone in item.zones where item.totalLength > 0 {
            let width = max(CGFloat(zone.length) / CGFloat(item.totalLength) * bounds.width, 4)
            let segment = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 6))
            segment.backgroundColor = .systemGreen
            segment.layer.cornerRadius = 3
            zoneBar.addSubview(segment)
        }

        let deleteButton = UIButton(type: .system)
        deleteButton.setTitle("Delete", for: .normal)
        deleteButton.tag = tag
        deleteButton.addTarget(target, action: selector, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, detailLabel, zoneBar, deleteButton])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            zoneBar.heightAnchor.constraint(equalToConstant: 6),
        ])

        // Position the zone segments after layout.
        DispatchQueue.main.async { [weak zoneBar] in
            guard let zoneBar, item.totalLength > 0 else { return }
            let barWidth = zoneBar.frame.width
            guard barWidth > 0 else { return }
            for (index, zone) in item.zones.enumerated() where index < zoneBar.subviews.count {
                let segment = zoneBar.subviews[index]
                let x = CGFloat(zone.offset) / CGFloat(item.totalLength) * barWidth
                let width = max(CGFloat(zone.length) / CGFloat(item.totalLength) * barWidth, 4)
                segment.frame.origin.x = x
                segment.frame.size.width = min(width, barWidth - x)
            }
        }
    }

    required init?(coder: NSCoder) { nil }
}
