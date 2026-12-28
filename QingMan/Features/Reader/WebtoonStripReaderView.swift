import SwiftUI
import UIKit

/// 原生 UIKit 韩漫条漫无缝竖屏阅读器：
/// - 0px 无缝分镜拼接（自动按真实原图宽高比动态排版，不裁切、不压缩）
/// - 支持双指缩放 (1x - 3x) & 双击局部放大
/// - 支持 CADisplayLink 60/120Hz 平滑自动滚屏
/// - 单图加载失败可点击原地重试，底部支持一键/拉动无缝衔接下一话
struct WebtoonStripReaderView: UIViewRepresentable {
    let chapter: ComicChapter
    let settings: ComicReaderSettings
    let isAutoScrolling: Bool
    let scrollToPageRequest: (id: UUID, index: Int)?

    let onTapToggleHUD: () -> Void
    let onVisiblePageChanged: (Int, Double) -> Void
    let onPauseAutoScroll: () -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPrevChapter: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let zoomScrollView = UIScrollView()
        zoomScrollView.delegate = context.coordinator
        zoomScrollView.minimumZoomScale = 1.0
        zoomScrollView.maximumZoomScale = 3.0
        zoomScrollView.bouncesZoom = true
        zoomScrollView.showsHorizontalScrollIndicator = false
        zoomScrollView.showsVerticalScrollIndicator = false
        zoomScrollView.backgroundColor = settings.canvasTheme.uiBackgroundColor

        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = CGFloat(settings.panelSpacing)
        layout.minimumInteritemSpacing = 0

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = settings.canvasTheme.uiBackgroundColor
        collectionView.dataSource = context.coordinator
        collectionView.delegate = context.coordinator
        collectionView.showsVerticalScrollIndicator = true
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.register(ComicPanelCell.self, forCellWithReuseIdentifier: ComicPanelCell.reuseID)
        collectionView.register(
            ComicChapterFooterView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: ComicChapterFooterView.reuseID
        )

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        zoomScrollView.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: zoomScrollView.frameLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: zoomScrollView.frameLayoutGuide.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: zoomScrollView.frameLayoutGuide.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: zoomScrollView.frameLayoutGuide.bottomAnchor),
        ])

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        singleTap.require(toFail: doubleTap)
        collectionView.addGestureRecognizer(singleTap)
        collectionView.addGestureRecognizer(doubleTap)

        context.coordinator.zoomScrollView = zoomScrollView
        context.coordinator.collectionView = collectionView
        context.coordinator.applyChapter(chapter)
        return zoomScrollView
    }

    func updateUIView(_ zoomScrollView: UIScrollView, context: Context) {
        let coord = context.coordinator
        coord.parent = self

        let bgColor = settings.canvasTheme.uiBackgroundColor
        zoomScrollView.backgroundColor = bgColor
        coord.collectionView?.backgroundColor = bgColor

        if let flow = coord.collectionView?.collectionViewLayout as? UICollectionViewFlowLayout {
            let newSpacing = CGFloat(settings.panelSpacing)
            if flow.minimumLineSpacing != newSpacing {
                flow.minimumLineSpacing = newSpacing
                flow.invalidateLayout()
            }
        }

        if coord.lastHorizontalInset != settings.horizontalInsetPercent {
            coord.lastHorizontalInset = settings.horizontalInsetPercent
            coord.collectionView?.collectionViewLayout.invalidateLayout()
        }

        if coord.chapterID != chapter.id || coord.pages.count != chapter.pages.count {
            coord.applyChapter(chapter)
        }

        if let req = scrollToPageRequest, req.id != coord.lastHandledScrollRequestID {
            coord.lastHandledScrollRequestID = req.id
            coord.scrollToPage(index: req.index)
        }

        coord.setAutoScroll(enabled: isAutoScrolling, speed: settings.autoScrollSpeed)
    }

    static func dismantleUIView(_ uiView: UIScrollView, coordinator: Coordinator) {
        coordinator.stopAutoScroll()
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIScrollViewDelegate {
        var parent: WebtoonStripReaderView
        weak var zoomScrollView: UIScrollView?
        weak var collectionView: UICollectionView?

        var chapterID: String = ""
        var pages: [ComicPageImage] = []
        var measuredAspectRatios: [String: CGFloat] = [:]
        var lastHorizontalInset: Double = 0
        var lastHandledScrollRequestID: UUID?

        private var displayLink: CADisplayLink?
        private var lastTickTimestamp: CFTimeInterval = 0
        private var autoScrollSpeed: Double = 65
        private var didTriggerSeamlessNext: Bool = false

        init(parent: WebtoonStripReaderView) {
            self.parent = parent
            self.lastHorizontalInset = parent.settings.horizontalInsetPercent
        }

        func applyChapter(_ chapter: ComicChapter) {
            chapterID = chapter.id
            pages = chapter.pages
            didTriggerSeamlessNext = false
            measuredAspectRatios.removeAll()
            for p in chapter.pages where p.width > 0 && p.height > 0 {
                measuredAspectRatios[p.id] = p.aspectRatio
            }
            zoomScrollView?.setZoomScale(1.0, animated: false)
            collectionView?.reloadData()
            collectionView?.setContentOffset(.zero, animated: false)
        }

        func scrollToPage(index: Int) {
            guard let cv = collectionView, index >= 0, index < pages.count else { return }
            let ip = IndexPath(item: index, section: 0)
            cv.scrollToItem(at: ip, at: .top, animated: false)
        }

        // MARK: - Zoom

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            if scrollView === zoomScrollView {
                return collectionView
            }
            return nil
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            parent.onTapToggleHUD()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let zsv = zoomScrollView else { return }
            if zsv.zoomScale > 1.1 {
                zsv.setZoomScale(1.0, animated: true)
            } else {
                zsv.setZoomScale(2.0, animated: true)
            }
        }

        // MARK: - Auto Scroll (CADisplayLink)

        func setAutoScroll(enabled: Bool, speed: Double) {
            autoScrollSpeed = max(20, min(260, speed))
            if enabled {
                if displayLink == nil {
                    lastTickTimestamp = 0
                    let link = CADisplayLink(target: self, selector: #selector(handleAutoScrollTick(_:)))
                    link.add(to: .main, forMode: .common)
                    displayLink = link
                }
            } else {
                stopAutoScroll()
            }
        }

        func stopAutoScroll() {
            displayLink?.invalidate()
            displayLink = nil
            lastTickTimestamp = 0
        }

        @objc private func handleAutoScrollTick(_ link: CADisplayLink) {
            guard let cv = collectionView else { return }
            if lastTickTimestamp == 0 {
                lastTickTimestamp = link.timestamp
                return
            }
            let dt = min(0.05, max(0, link.timestamp - lastTickTimestamp))
            lastTickTimestamp = link.timestamp

            let maxOffsetY = max(0, cv.contentSize.height - cv.bounds.height)
            let nextY = cv.contentOffset.y + CGFloat(autoScrollSpeed * dt)
            if nextY >= maxOffsetY {
                cv.contentOffset.y = maxOffsetY
                stopAutoScroll()
                parent.onPauseAutoScroll()
                if parent.settings.seamlessNextChapter && !parent.chapter.nextURL.isEmpty && !didTriggerSeamlessNext {
                    didTriggerSeamlessNext = true
                    parent.onRequestNextChapter()
                }
            } else {
                cv.contentOffset.y = nextY
            }
        }

        // MARK: - UICollectionViewDataSource

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            pages.count
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ComicPanelCell.reuseID,
                for: indexPath
            ) as? ComicPanelCell else {
                return UICollectionViewCell()
            }
            let page = pages[indexPath.item]
            let insetFraction = CGFloat(max(0, min(15, parent.settings.horizontalInsetPercent))) / 100.0
            let horizontalPadding = collectionView.bounds.width * insetFraction

            cell.configure(
                page: page,
                chapterReferer: parent.chapter.url,
                horizontalPadding: horizontalPadding
            ) { [weak self, weak collectionView] loadedImage in
                guard let self, let collectionView, let loadedImage else { return }
                guard loadedImage.size.width > 0, loadedImage.size.height > 0 else { return }
                let realRatio = max(0.08, min(6.0, loadedImage.size.width / loadedImage.size.height))
                let oldRatio = self.measuredAspectRatios[page.id]
                if oldRatio == nil || abs((oldRatio ?? 0) - realRatio) > 0.015 {
                    self.measuredAspectRatios[page.id] = realRatio
                    UIView.performWithoutAnimation {
                        collectionView.collectionViewLayout.invalidateLayout()
                    }
                }
            }
            return cell
        }

        func collectionView(
            _ collectionView: UICollectionView,
            layout collectionViewLayout: UICollectionViewLayout,
            sizeForItemAt indexPath: IndexPath
        ) -> CGSize {
            let fullWidth = max(1, collectionView.bounds.width)
            let insetFraction = CGFloat(max(0, min(15, parent.settings.horizontalInsetPercent))) / 100.0
            let contentWidth = max(120, fullWidth * (1.0 - insetFraction * 2.0))
            let page = pages[indexPath.item]
            let ratio = measuredAspectRatios[page.id] ?? page.aspectRatio
            let height = max(160, round(contentWidth / ratio))
            return CGSize(width: fullWidth, height: height)
        }

        func collectionView(
            _ collectionView: UICollectionView,
            viewForSupplementaryElementOfKind kind: String,
            at indexPath: IndexPath
        ) -> UICollectionReusableView {
            guard kind == UICollectionView.elementKindSectionFooter,
                  let footer = collectionView.dequeueReusableSupplementaryView(
                    ofKind: kind,
                    withReuseIdentifier: ComicChapterFooterView.reuseID,
                    for: indexPath
                  ) as? ComicChapterFooterView else {
                return UICollectionReusableView()
            }
            footer.configure(
                chapterTitle: parent.chapter.title,
                hasPrev: !parent.chapter.prevURL.isEmpty,
                hasNext: !parent.chapter.nextURL.isEmpty,
                onPrev: { [weak self] in self?.parent.onRequestPrevChapter() },
                onNext: { [weak self] in self?.parent.onRequestNextChapter() }
            )
            return footer
        }

        func collectionView(
            _ collectionView: UICollectionView,
            layout collectionViewLayout: UICollectionViewLayout,
            referenceSizeForFooterInSection section: Int
        ) -> CGSize {
            CGSize(width: max(1, collectionView.bounds.width), height: 150)
        }

        // MARK: - Scroll Tracking

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            if scrollView === collectionView && displayLink != nil {
                stopAutoScroll()
                parent.onPauseAutoScroll()
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === collectionView else { return }
            let centerPoint = CGPoint(x: scrollView.bounds.midX, y: scrollView.contentOffset.y + scrollView.bounds.height * 0.35)
            if let ip = collectionView?.indexPathForItem(at: centerPoint) {
                parent.onVisiblePageChanged(ip.item, Double(scrollView.contentOffset.y))
            }

            // 触底拉动超过 70pt 自动无缝进入下一话
            let maxOffsetY = scrollView.contentSize.height - scrollView.bounds.height
            if parent.settings.seamlessNextChapter,
               !parent.chapter.nextURL.isEmpty,
               !didTriggerSeamlessNext,
               maxOffsetY > 120,
               scrollView.contentOffset.y > maxOffsetY + 72 {
                didTriggerSeamlessNext = true
                parent.onRequestNextChapter()
            }
        }
    }
}

/// 单个高清条漫分镜 Cell（支持加载动画与点击重试）
private final class ComicPanelCell: UICollectionViewCell {
    static let reuseID = "ComicPanelCell"

    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let retryButton = UIButton(type: .system)
    private let pageBadge = UILabel()

    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var loadTask: Task<Void, Never>?
    private var currentPage: ComicPageImage?
    private var currentReferer: String = ""
    private var onImageLoaded: ((UIImage?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear

        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)

        let lc = imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
        let tc = imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        leadingConstraint = lc
        trailingConstraint = tc

        NSLayoutConstraint.activate([
            lc,
            tc,
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        spinner.color = .lightGray
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(spinner)

        pageBadge.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        pageBadge.textColor = .secondaryLabel
        pageBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(pageBadge)

        retryButton.setTitle("加载失败 · 点击重试", for: .normal)
        retryButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        retryButton.tintColor = UIColor(red: 0.957, green: 0.247, blue: 0.435, alpha: 1)
        retryButton.isHidden = true
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)
        contentView.addSubview(retryButton)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: -12),
            pageBadge.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            pageBadge.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 8),
            retryButton.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            retryButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        imageView.image = nil
        retryButton.isHidden = true
        pageBadge.isHidden = false
        spinner.stopAnimating()
    }

    func configure(
        page: ComicPageImage,
        chapterReferer: String,
        horizontalPadding: CGFloat,
        onLoaded: @escaping (UIImage?) -> Void
    ) {
        currentPage = page
        currentReferer = page.referer.isEmpty ? chapterReferer : page.referer
        onImageLoaded = onLoaded

        leadingConstraint?.constant = horizontalPadding
        trailingConstraint?.constant = -horizontalPadding
        pageBadge.text = "P\(page.index + 1)"

        startLoading(forceReload: false)
    }

    private func startLoading(forceReload: Bool) {
        guard let page = currentPage else { return }
        loadTask?.cancel()
        imageView.image = nil
        retryButton.isHidden = true
        pageBadge.isHidden = false
        spinner.startAnimating()

        let url = page.url
        let ref = currentReferer
        loadTask = Task { @MainActor [weak self] in
            let img = await ComicImageLoader.shared.loadImage(urlString: url, referer: ref, forceReload: forceReload)
            guard !Task.isCancelled, let self, self.currentPage?.id == page.id else { return }
            self.spinner.stopAnimating()
            if let img {
                self.pageBadge.isHidden = true
                self.retryButton.isHidden = true
                self.imageView.image = img
                self.onImageLoaded?(img)
            } else {
                self.pageBadge.isHidden = true
                self.retryButton.isHidden = false
            }
        }
    }

    @objc private func handleRetry() {
        startLoading(forceReload: true)
    }
}

/// 章节末尾切话 Footer
private final class ComicChapterFooterView: UICollectionReusableView {
    static let reuseID = "ComicChapterFooterView"

    private let titleLabel = UILabel()
    private let prevButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private var onPrev: (() -> Void)?
    private var onNext: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .secondaryLabel
        titleLabel.textAlignment = .center

        prevButton.setTitle("上一话", for: .normal)
        prevButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        prevButton.backgroundColor = UIColor.secondarySystemFill
        prevButton.setTitleColor(.label, for: .normal)
        prevButton.layer.cornerRadius = 12
        prevButton.addTarget(self, action: #selector(tapPrev), for: .touchUpInside)

        nextButton.setTitle("继续看下一话 →", for: .normal)
        nextButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .bold)
        nextButton.backgroundColor = UIColor(red: 0.957, green: 0.247, blue: 0.435, alpha: 1)
        nextButton.setTitleColor(.white, for: .normal)
        nextButton.layer.cornerRadius = 12
        nextButton.addTarget(self, action: #selector(tapNext), for: .touchUpInside)

        let hStack = UIStackView(arrangedSubviews: [prevButton, nextButton])
        hStack.axis = .horizontal
        hStack.spacing = 12
        hStack.distribution = .fillEqually

        let vStack = UIStackView(arrangedSubviews: [titleLabel, hStack])
        vStack.axis = .vertical
        vStack.spacing = 14
        vStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            vStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            vStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            prevButton.heightAnchor.constraint(equalToConstant: 44),
            nextButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        chapterTitle: String,
        hasPrev: Bool,
        hasNext: Bool,
        onPrev: @escaping () -> Void,
        onNext: @escaping () -> Void
    ) {
        titleLabel.text = "本话已完 · \(chapterTitle)"
        prevButton.isEnabled = hasPrev
        prevButton.alpha = hasPrev ? 1.0 : 0.4
        nextButton.isEnabled = hasNext
        nextButton.alpha = hasNext ? 1.0 : 0.45
        nextButton.setTitle(hasNext ? "继续看下一话 →" : "已是最后一话", for: .normal)
        self.onPrev = onPrev
        self.onNext = onNext
    }

    @objc private func tapPrev() { onPrev?() }
    @objc private func tapNext() { onNext?() }
}
