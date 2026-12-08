//
//  OCREngine.swift
//  PasteKit
//
//  本地离线 OCR。用 macOS 自带的 Vision，不联网、不加依赖、几乎不增加包体积。
//
//  两个用途：
//  · 图片条目「提取文字并粘贴」；
//  · 复制图片后异步跑一次，把文字写进索引，之后搜关键词能搜到截图。
//

import Foundation
import Vision
import CoreGraphics
import ImageIO
import AppKit

enum OCREngine {

    /// 识别语言：简繁中文 + 英文。Vision 会按可用性自动降级。
    static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

    /// 单张图最长边超过这个值就先缩小，避免 5K 截图把识别拖到几秒。
    private static let maxPixel: CGFloat = 2200

    /// 对磁盘上的图片做 OCR。返回识别出的文字（可能为空）。
    /// 该函数是同步阻塞的，调用方应放到后台队列。
    static func recognizeText(in url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = downsampledImage(from: source) else { return nil }
        return recognizeText(in: image)
    }

    static func recognizeText(in data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = downsampledImage(from: source) else { return nil }
        return recognizeText(in: image)
    }

    static func recognizeText(in image: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if let languages = availableLanguages() {
            request.recognitionLanguages = languages
        }

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            NSLog("PasteKit OCR 失败: \(error)")
            return nil
        }

        guard let observations = request.results, !observations.isEmpty else { return nil }

        // 按阅读顺序（从上到下、从左到右）拼接，保留段落换行
        let lines: [String] = observations.compactMap { observation in
            observation.topCandidates(1).first?.string
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// 系统实际支持的识别语言。只查一次——这一步要读系统资源，别每张图都做。
    private static let supportedLanguages: [String] = {
        (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
    }()

    /// 在「想要的语言」里挑出「系统支持的」。
    /// 直接把不认识的语言塞给 Vision 会让整个请求抛错（例如没装中文语言包的机器），
    /// 所以先取交集；一个都不剩时返回 nil，交给 Vision 用默认语言。
    static func usableLanguages(requested: [String], supported: [String]) -> [String]? {
        guard !supported.isEmpty else { return nil }
        let usable = requested.filter { supported.contains($0) }
        return usable.isEmpty ? nil : usable
    }

    private static func availableLanguages() -> [String]? {
        usableLanguages(requested: recognitionLanguages, supported: supportedLanguages)
    }

    private static func downsampledImage(from source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
