//
//  MediaItem.swift
//  MediaHTTPCacheDemo
//
//  Swift version of SGMediaItem.
//

import Foundation

struct MediaItem {

    let url: URL
    let title: String

    /// Demo entries: MP4 videos (incl. the AirPlay use case) and one HLS stream.
    static let items: [MediaItem] = [
        MediaItem(url: URL(string: "https://media.w3.org/2010/05/sintel/trailer.mp4")!,
                  title: "Sintel Trailer (MP4)"),
        MediaItem(url: URL(string: "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4")!,
                  title: "Big Buck Bunny (MP4) & AirPlay"),
        MediaItem(url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!,
                  title: "Apple HLS 示例流"),
    ]
}
