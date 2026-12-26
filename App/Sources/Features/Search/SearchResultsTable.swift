import CoreText
import SwiftUI
import UIKit

// Native UIKit table and search field for `FoodSearchView`. Replacing SwiftUI's `List`
// (`UICollectionView` + per-cell `ViewGraph` + `preferredLayoutAttributesFitting`) with reused
// fixed-height `UITableViewCell`s eliminates cell creation, sizing, and diff overhead while
// typing and scrolling.

// MARK: - Row model

enum SearchTableRow {
    case databaseError(message: String)
    case header(title: String, count: Int?, isLoading: Bool, bottomPadding: CGFloat)
    case favorites(items: [(item: FoodItem, grams: Double)])
    case food(item: FoodItem, grams: Double, highlightWords: [String], isChecked: Bool, showsSeparator: Bool)
    case emptyHint(message: String)
    case attribution
}

// MARK: - Shared visual constants (cached once)

@MainActor
enum SearchTableStyle {
    static let raisedBg = UIColor(Theme.raised)
    static let raised2Bg = UIColor(Theme.raised2)
    static let accentBg = UIColor(Theme.accent)
    static let separatorColor = UIColor(Theme.hex(0x444444))
    static let textPrimary = UIColor(Theme.textPrimary)
    static let textBody = UIColor(Theme.textBody)
    static let textSecondary = UIColor(Theme.textSecondary)
    static let textTertiary = UIColor(Theme.textTertiary)
    static let onAccent = UIColor(Theme.onAccent)
    static let overTarget = UIColor(Theme.overTarget)

    static let nameFont = scaledFont("DMSans-Regular", size: 15, style: .subheadline)
    static let nameBoldFont = scaledFont("DMSans-Bold", size: 15, style: .subheadline)
    static let detailFont = scaledFont("DMSans-Regular", size: 14, style: .caption1, monospacedDigits: true)
    static let headerFont = scaledFont("DMSans-Medium", size: 16, style: .headline)
    static let countFont = scaledFont("DMSans-Regular", size: 14, style: .callout, monospacedDigits: true)
    static let favoriteNameFont = scaledFont("DMSans-Regular", size: 12.5, style: .caption2)
    static let footerFont = scaledFont("DMSans-Regular", size: 11, style: .caption2)
    static let headlineFont = scaledFont("DMSans-Medium", size: 15, style: .headline)
    static let captionFont = scaledFont("DMSans-Regular", size: 12, style: .caption1)
    static let searchFieldFont = scaledFont("DMSans-Regular", size: 16, style: .body)

    static let flameImage: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        return UIImage(systemName: "flame.fill", withConfiguration: config)?
            .withTintColor(textBody, renderingMode: .alwaysOriginal)
    }()

    static let plusImage: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        return UIImage(systemName: "plus", withConfiguration: config)?
            .withTintColor(textPrimary, renderingMode: .alwaysOriginal)
    }()

    static let checkmarkImage: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        return UIImage(systemName: "checkmark", withConfiguration: config)?
            .withTintColor(onAccent, renderingMode: .alwaysOriginal)
    }()

    static let favoriteBadgePlus: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        return UIImage(systemName: "plus", withConfiguration: config)?
            .withTintColor(textPrimary, renderingMode: .alwaysOriginal)
    }()

    static func scaledFont(_ name: String, size: CGFloat, style: UIFont.TextStyle,
                           monospacedDigits: Bool = false) -> UIFont {
        var base = UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size)
        if monospacedDigits {
            let descriptor = base.fontDescriptor.addingAttributes([
                .featureSettings: [[
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]]
            ])
            base = UIFont(descriptor: descriptor, size: size)
        }
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }

    static func highlightWords(for query: String?) -> [String] {
        guard let query, !query.isEmpty else { return [] }
        return query
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
    }

    static func nameAttributed(name: String, brand: String?, highlightWords: [String]) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: name,
            attributes: [.font: nameFont, .foregroundColor: textPrimary]
        )
        if !highlightWords.isEmpty {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            for word in highlightWords {
                var searchRange = name.startIndex..<name.endIndex
                while let found = name.range(of: word, options: options, range: searchRange) {
                    let nsRange = NSRange(found, in: name)
                    result.addAttribute(.font, value: nameBoldFont, range: nsRange)
                    guard found.upperBound < name.endIndex else { break }
                    searchRange = found.upperBound..<name.endIndex
                }
            }
        }
        if let brand, !brand.isEmpty {
            result.append(NSAttributedString(
                string: " · \(brand)",
                attributes: [.font: nameFont, .foregroundColor: textTertiary]
            ))
        }
        return result
    }

    static func detailAttributed(item: FoodItem, grams: Double) -> (attributed: NSAttributedString, accessibility: String) {
        let shownGrams: Double
        if grams > 0 {
            shownGrams = grams
        } else if item.source == .quickAdd {
            shownGrams = 100
        } else if let serving = item.servingGrams, serving > 0 {
            shownGrams = serving
        } else {
            shownGrams = 100
        }

        let scale = shownGrams / 100
        let kcal = FoodRowView.formatInt(item.per100.calories * scale)
        let carbs = FoodRowView.formatInt(item.per100.carbs * scale)
        let protein = FoodRowView.formatInt(item.per100.protein * scale)
        let fat = FoodRowView.formatInt(item.per100.fat * scale)
        let qty = item.source == .quickAdd
            ? "Ajout rapide"
            : "\(FoodRowView.formatInt(shownGrams)) \(item.unitSymbol)"

        let attrs: [NSAttributedString.Key: Any] = [.font: detailFont, .foregroundColor: textBody]
        let out = NSMutableAttributedString(string: kcal, attributes: attrs)
        if let flameImage {
            let attachment = NSTextAttachment()
            attachment.image = flameImage
            let size = flameImage.size
            attachment.bounds = CGRect(x: 0, y: -0.5, width: size.width, height: size.height)
            out.append(NSAttributedString(attachment: attachment))
        }
        out.append(NSAttributedString(string: "  \(carbs)G  \(protein)P  \(fat)L  •  \(qty)", attributes: attrs))

        let brandSuffix = (item.brand?.isEmpty == false) ? " · \(item.brand!)" : ""
        let a11y = "\(item.name)\(brandSuffix), \(kcal) kcal, \(carbs)G \(protein)P \(fat)L, \(qty)"
        return (out, a11y)
    }
}

// MARK: - Icon resolver (same precedence as FoodIconView, without SwiftUI overhead)

@MainActor
enum SearchIconResolver {
    enum SyncResult {
        case emoji(UIImage)
        case illustration(UIImage)
        case pending(foodId: Int64?, illustrationName: String?, searchName: String)
    }

    static var genericImage: UIImage? { FoodEmojiMatcher.image(FoodAutoIcon.generic) }

    static func resolveSync(item: FoodItem, pixelSide: Int) -> SyncResult {
        let foodId = item.source == .openNutrition ? item.ref.flatMap { Int64($0) } : nil
        let manual = FoodIconOverrides.shared.icon(for: item.id)
        let manualIllustration = manual.flatMap(FoodIconOverrides.illustration)
        let manualFluent = (manual != nil && manualIllustration == nil) ? manual : nil

        if manualIllustration == nil {
            if let manualFluent, let img = FoodEmojiMatcher.image(manualFluent) { return .emoji(img) }
            if let fluent = item.fluent, !fluent.isEmpty, let img = FoodEmojiMatcher.image(fluent) {
                return .emoji(img)
            }
            if foodId == nil, let matched = FoodEmojiMatcher.match(name: item.name),
               let img = FoodEmojiMatcher.image(matched) {
                return .emoji(img)
            }
            if item.icon == nil, let foodId,
               let cached = FoodIconLoader.cachedIconNames(forFoodId: foodId),
               let fluent = cached.fluent, let img = FoodEmojiMatcher.image(fluent) {
                return .emoji(img)
            }
        }

        let illustrationName: String? = manualIllustration
            ?? ((item.icon?.isEmpty ?? true) ? nil : item.icon)
            ?? (foodId.flatMap { FoodIconLoader.cachedIconNames(forFoodId: $0)?.icon })
        if let illustrationName,
           let img = FoodIconLoader.memoryImage(name: illustrationName, pixelSide: pixelSide) {
            return .illustration(img)
        }

        return .pending(foodId: foodId, illustrationName: illustrationName, searchName: item.name)
    }

    static func resolveAsync(foodId: Int64?, illustrationName: String?, searchName: String,
                             pixelSide: Int) async -> (UIImage, isEmoji: Bool)? {
        var name = illustrationName
        if name == nil, let foodId {
            let names = await FoodIconLoader.shared.iconNames(forFoodId: foodId)
            guard !Task.isCancelled else { return nil }
            if let fluent = names.fluent, let img = FoodEmojiMatcher.image(fluent) {
                return (img, true)
            }
            name = names.icon
        }
        if name == nil {
            switch await FoodAutoIcon.shared.icon(for: searchName) {
            case .emoji(let emoji):
                guard !Task.isCancelled else { return nil }
                if let img = FoodEmojiMatcher.image(emoji) { return (img, true) }
            case .illustration(let illustration):
                name = illustration
            case nil:
                break
            }
        }
        guard let name, !Task.isCancelled else { return nil }
        guard let img = await FoodIconLoader.shared.image(name: name, pixelSide: pixelSide),
              !Task.isCancelled else { return nil }
        return (img, false)
    }
}

// MARK: - Table coordinator & UIViewRepresentable

/// Drives `UITableView` directly from `SearchController` without SwiftUI diffing per keystroke.
@MainActor
final class SearchTableAdapter: NSObject, UITableViewDataSource, UITableViewDelegate {
    var rows: [SearchTableRow] = []
    var onOpen: (FoodItem) -> Void = { _ in }
    var onToggle: (FoodItem, Double) -> Void = { _, _ in }
    var onLogFavorite: (FoodItem, Double) -> Void = { _, _ in }
    var onRemoveFavorite: (FoodItem) -> Void = { _ in }
    weak var tableView: UITableView?

    private static let foodReuse = "food"
    private static let headerReuse = "header"
    private static let favoritesReuse = "favorites"
    private static let attributionReuse = "attribution"
    private static let errorReuse = "error"
    private static let emptyReuse = "empty"

    func attach(to tableView: UITableView) {
        self.tableView = tableView
        tableView.backgroundColor = SearchTableStyle.raisedBg
        tableView.separatorStyle = .singleLine
        tableView.separatorColor = SearchTableStyle.separatorColor
        tableView.keyboardDismissMode = .onDrag
        tableView.sectionHeaderTopPadding = 0
        tableView.estimatedRowHeight = 0
        tableView.estimatedSectionHeaderHeight = 0
        tableView.estimatedSectionFooterHeight = 0
        tableView.tableFooterView = UIView(frame: .zero)
        tableView.cellLayoutMarginsFollowReadableWidth = false
        tableView.register(SearchFoodCell.self, forCellReuseIdentifier: Self.foodReuse)
        tableView.register(SearchHeaderCell.self, forCellReuseIdentifier: Self.headerReuse)
        tableView.register(SearchFavoritesCell.self, forCellReuseIdentifier: Self.favoritesReuse)
        tableView.register(SearchAttributionCell.self, forCellReuseIdentifier: Self.attributionReuse)
        tableView.register(SearchErrorCell.self, forCellReuseIdentifier: Self.errorReuse)
        tableView.register(SearchEmptyHintCell.self, forCellReuseIdentifier: Self.emptyReuse)
        tableView.dataSource = self
        tableView.delegate = self
    }

    func update(rows: [SearchTableRow], scrollToTop: Bool) {
        self.rows = rows
        guard let tableView else { return }
        UIView.performWithoutAnimation {
            tableView.reloadData()
            if scrollToTop, tableView.contentOffset.y > -tableView.adjustedContentInset.top {
                tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
            }
        }
    }

    /// Re-applies icons to currently visible rows after a batch icon-name prefetch completes.
    func refreshVisibleIcons() {
        guard let tableView else { return }
        for cell in tableView.visibleCells {
            if let foodCell = cell as? SearchFoodCell {
                foodCell.refreshIconIfPending()
            } else if let favCell = cell as? SearchFavoritesCell {
                favCell.refreshIcons(force: false)
            }
        }
    }

    /// Re-resolves icons for all visible rows (e.g. after returning from a sheet where the user
    /// may have picked a custom icon override).
    func refreshAllVisibleIcons() {
        guard let tableView else { return }
        for cell in tableView.visibleCells {
            if let foodCell = cell as? SearchFoodCell {
                foodCell.refreshIcon()
            } else if let favCell = cell as? SearchFavoritesCell {
                favCell.refreshIcons(force: true)
            }
        }
    }

    // MARK: UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard indexPath.row < rows.count else { return UITableViewCell() }
        switch rows[indexPath.row] {
        case .food(let item, let grams, let highlightWords, let isChecked, let showsSeparator):
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.foodReuse, for: indexPath) as! SearchFoodCell
            cell.configure(
                item: item,
                grams: grams,
                highlightWords: highlightWords,
                isChecked: isChecked,
                showsSeparator: showsSeparator,
                adapter: self
            )
            return cell

        case .header(let title, let count, let isLoading, let bottomPadding):
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.headerReuse, for: indexPath) as! SearchHeaderCell
            cell.configure(title: title, count: count, isLoading: isLoading, bottomPadding: bottomPadding)
            return cell

        case .favorites(let items):
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.favoritesReuse, for: indexPath) as! SearchFavoritesCell
            cell.configure(items: items, adapter: self)
            return cell

        case .attribution:
            return tableView.dequeueReusableCell(withIdentifier: Self.attributionReuse, for: indexPath)

        case .databaseError(let message):
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.errorReuse, for: indexPath) as! SearchErrorCell
            cell.configure(message: message)
            return cell

        case .emptyHint(let message):
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.emptyReuse, for: indexPath) as! SearchEmptyHintCell
            cell.configure(message: message)
            return cell
        }
    }

    // MARK: UITableViewDelegate

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        guard indexPath.row < rows.count else { return 0 }
        let isAccessibility = tableView.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        switch rows[indexPath.row] {
        case .food:
            let needed = ceil(SearchTableStyle.nameFont.lineHeight + SearchTableStyle.detailFont.lineHeight + 24)
            return max(62, needed)
        case .header(_, _, _, let bottomPadding):
            return max(38, ceil(SearchTableStyle.headerFont.lineHeight + 18)) + bottomPadding
        case .favorites:
            return isAccessibility ? 76 : 68
        case .attribution:
            return 34
        case .databaseError:
            return 84
        case .emptyHint:
            return 140
        }
    }
}

/// Allows vertical drags starting on row buttons to scroll immediately.
private final class SearchTableView: UITableView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

/// Allows horizontal drags starting on favorite tile buttons to scroll immediately.
private final class SearchHorizontalScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

struct SearchResultsTableView: UIViewRepresentable {
    let adapter: SearchTableAdapter

    func makeUIView(context: Context) -> UITableView {
        let tableView = SearchTableView(frame: .zero, style: .plain)
        adapter.attach(to: tableView)
        return tableView
    }

    func updateUIView(_ uiView: UITableView, context: Context) {
        if adapter.tableView !== uiView {
            adapter.attach(to: uiView)
        }
    }
}

// MARK: - Cells

private final class SearchFoodCell: UITableViewCell {
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let detailLabel = UILabel()
    private let rowButton = UIButton(type: .custom)
    private let checkButton = UIButton(type: .custom)
    private let checkCircle = UIView()
    private let checkIcon = UIImageView()

    private var item: FoodItem?
    private var grams: Double = 100
    private var isEmojiIcon = true
    private var isIconPending = false
    private var iconTask: Task<Void, Never>?
    private weak var adapter: SearchTableAdapter?

    private static let hiddenSeparator = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude)
    /// 13 pt leading inset + 38 pt icon + 14 pt gap (matches `FoodRowView.textLeading` + row inset).
    private static let foodSeparator = UIEdgeInsets(top: 0, left: 13 + FoodRowView.textLeading, bottom: 0, right: 0)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        isAccessibilityElement = false
        contentView.isAccessibilityElement = false

        rowButton.backgroundColor = .clear
        rowButton.isAccessibilityElement = true
        rowButton.accessibilityTraits = .button
        rowButton.addTarget(self, action: #selector(rowTapped), for: .touchUpInside)
        contentView.addSubview(rowButton)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.isAccessibilityElement = false
        contentView.addSubview(iconView)

        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        nameLabel.isAccessibilityElement = false
        contentView.addSubview(nameLabel)

        detailLabel.numberOfLines = 1
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.isUserInteractionEnabled = false
        detailLabel.isAccessibilityElement = false
        contentView.addSubview(detailLabel)

        checkCircle.layer.cornerRadius = 14
        checkCircle.isUserInteractionEnabled = false
        checkIcon.contentMode = .center
        checkIcon.isUserInteractionEnabled = false
        checkCircle.addSubview(checkIcon)

        checkButton.isAccessibilityElement = true
        checkButton.accessibilityTraits = .button
        checkButton.addSubview(checkCircle)
        checkButton.addTarget(self, action: #selector(checkTapped), for: .touchUpInside)
        contentView.addSubview(checkButton)

        accessibilityElements = [rowButton, checkButton]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconTask?.cancel()
        iconTask = nil
        item = nil
        isIconPending = false
    }

    func configure(item: FoodItem, grams: Double, highlightWords: [String], isChecked: Bool,
                   showsSeparator: Bool, adapter: SearchTableAdapter) {
        self.item = item
        self.grams = grams
        self.adapter = adapter

        let bg = isChecked ? SearchTableStyle.raised2Bg : SearchTableStyle.raisedBg
        backgroundColor = bg
        contentView.backgroundColor = bg
        separatorInset = showsSeparator ? Self.foodSeparator : Self.hiddenSeparator

        nameLabel.attributedText = SearchTableStyle.nameAttributed(
            name: item.name, brand: item.brand, highlightWords: highlightWords
        )
        let detail = SearchTableStyle.detailAttributed(item: item, grams: grams)
        detailLabel.attributedText = detail.attributed
        rowButton.accessibilityLabel = detail.accessibility

        checkCircle.backgroundColor = isChecked ? SearchTableStyle.accentBg : SearchTableStyle.raised2Bg
        checkIcon.image = isChecked ? SearchTableStyle.checkmarkImage : SearchTableStyle.plusImage
        checkButton.accessibilityLabel = isChecked ? "Retirer \(item.name)" : "Noter \(item.name)"

        applyIcon(for: item)
    }

    func refreshIconIfPending() {
        guard isIconPending, let item else { return }
        applyIcon(for: item)
    }

    func refreshIcon() {
        guard let item else { return }
        applyIcon(for: item)
    }

    private func applyIcon(for item: FoodItem) {
        iconTask?.cancel()
        iconTask = nil
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        let pixelSide = max(Int((34 * scale).rounded()), 1)
        switch SearchIconResolver.resolveSync(item: item, pixelSide: pixelSide) {
        case .emoji(let image):
            isIconPending = false
            setIcon(image, isEmoji: true)
        case .illustration(let image):
            isIconPending = false
            setIcon(image, isEmoji: false)
        case .pending(let foodId, let illustrationName, let searchName):
            isIconPending = true
            setIcon(SearchIconResolver.genericImage, isEmoji: true)
            let expectedID = item.id
            iconTask = Task { @MainActor [weak self] in
                guard let resolved = await SearchIconResolver.resolveAsync(
                    foodId: foodId, illustrationName: illustrationName, searchName: searchName, pixelSide: pixelSide
                ) else { return }
                guard let self, self.item?.id == expectedID, !Task.isCancelled else { return }
                self.isIconPending = false
                self.setIcon(resolved.0, isEmoji: resolved.isEmoji)
            }
        }
    }

    private func setIcon(_ image: UIImage?, isEmoji: Bool) {
        let changedSide = isEmojiIcon != isEmoji
        isEmojiIcon = isEmoji
        iconView.image = image
        if changedSide { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let h = contentView.bounds.height

        let checkX = w - 10 - 36
        rowButton.frame = CGRect(x: 0, y: 0, width: max(0, checkX), height: h)
        checkButton.frame = CGRect(x: checkX, y: (h - 44) * 0.5, width: 36, height: 44)
        checkCircle.frame = CGRect(x: 4, y: 8, width: 28, height: 28)
        checkIcon.frame = checkCircle.bounds

        // Fluent emoji drawn at 30 pt (80% of 38), illustrations at 34 pt (90% of 38).
        let iconSide: CGFloat = isEmojiIcon ? 30 : 34
        let iconBoxCenterX: CGFloat = 13 + 19
        let iconBoxCenterY: CGFloat = h * 0.5
        iconView.frame = CGRect(
            x: iconBoxCenterX - iconSide * 0.5,
            y: iconBoxCenterY - iconSide * 0.5,
            width: iconSide,
            height: iconSide
        )

        let textX: CGFloat = 13 + FoodRowView.textLeading
        let textW = max(0, checkX - textX - 4)
        let nameH = ceil(SearchTableStyle.nameFont.lineHeight)
        let detailH = ceil(SearchTableStyle.detailFont.lineHeight)
        let totalTextH = nameH + 2 + detailH
        let topY = ((h - totalTextH) * 0.5).rounded()
        nameLabel.frame = CGRect(x: textX, y: topY, width: textW, height: nameH)
        detailLabel.frame = CGRect(x: textX, y: topY + nameH + 2, width: textW, height: detailH)
    }

    @objc private func rowTapped() {
        guard let item else { return }
        adapter?.onOpen(item)
    }

    @objc private func checkTapped() {
        guard let item else { return }
        adapter?.onToggle(item, grams)
    }
}

private final class SearchHeaderCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var bottomPadding: CGFloat = 0

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = SearchTableStyle.raisedBg
        contentView.backgroundColor = SearchTableStyle.raisedBg
        separatorInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude)

        titleLabel.font = SearchTableStyle.headerFont
        titleLabel.textColor = SearchTableStyle.textPrimary
        titleLabel.accessibilityTraits = .header
        contentView.addSubview(titleLabel)

        countLabel.font = SearchTableStyle.countFont
        countLabel.textColor = SearchTableStyle.textTertiary
        contentView.addSubview(countLabel)

        spinner.color = SearchTableStyle.textTertiary
        spinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        spinner.hidesWhenStopped = true
        contentView.addSubview(spinner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, count: Int?, isLoading: Bool, bottomPadding: CGFloat) {
        titleLabel.text = title
        self.bottomPadding = bottomPadding
        if isLoading {
            countLabel.isHidden = true
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
            if let count, count > 0 {
                countLabel.text = String(count)
                countLabel.isHidden = false
            } else {
                countLabel.isHidden = true
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = contentView.bounds.height
        let titleSize = titleLabel.sizeThatFits(CGSize(width: contentView.bounds.width - 64, height: h))
        let topY = max(18, h - bottomPadding - titleSize.height)
        titleLabel.frame = CGRect(x: 16, y: topY, width: titleSize.width, height: titleSize.height)
        if !countLabel.isHidden {
            let countSize = countLabel.sizeThatFits(CGSize(width: 80, height: h))
            countLabel.frame = CGRect(
                x: titleLabel.frame.maxX + 6,
                y: titleLabel.frame.midY - countSize.height * 0.5,
                width: countSize.width,
                height: countSize.height
            )
        }
        if spinner.isAnimating {
            spinner.center = CGPoint(x: titleLabel.frame.maxX + 16, y: titleLabel.frame.midY)
        }
    }
}

private final class SearchFavoritesCell: UITableViewCell {
    private let scrollView = SearchHorizontalScrollView()
    private var tiles: [SearchFavoriteTileButton] = []
    private var renderedKey: [String] = []

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = SearchTableStyle.raisedBg
        contentView.backgroundColor = SearchTableStyle.raisedBg
        separatorInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude)

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        contentView.addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(items: [(item: FoodItem, grams: Double)], adapter: SearchTableAdapter) {
        let key = items.map { "\($0.item.id)|\($0.item.name)|\(Int($0.grams.rounded()))" }
        guard key != renderedKey else {
            for tile in tiles { tile.adapter = adapter }
            return
        }
        renderedKey = key

        for tile in tiles { tile.removeFromSuperview() }
        tiles.removeAll(keepingCapacity: true)

        var x: CGFloat = 0
        for entry in items {
            let tile = SearchFavoriteTileButton(item: entry.item, grams: entry.grams, adapter: adapter)
            tile.frame = CGRect(x: x, y: 0, width: 92, height: 64)
            scrollView.addSubview(tile)
            tiles.append(tile)
            x += 92 + 4
        }
        scrollView.contentSize = CGSize(width: max(0, x - 4), height: 64)
    }

    func refreshIcons(force: Bool) {
        for tile in tiles {
            if force { tile.refreshIcon() } else { tile.refreshIconIfPending() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = contentView.bounds
    }
}

private final class SearchFavoriteMenuDelegate: NSObject, UIContextMenuInteractionDelegate {
    private weak var owner: SearchFavoriteTileButton?

    init(owner: SearchFavoriteTileButton) { self.owner = owner }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let tile = self?.owner else { return nil }
            let quantity = UIAction(title: "Choisir la quantité", image: UIImage(systemName: "slider.horizontal.3")) { _ in
                tile.adapter?.onOpen(tile.item)
            }
            let remove = UIAction(title: "Retirer des favoris", image: UIImage(systemName: "star.slash"),
                                  attributes: .destructive) { _ in
                tile.adapter?.onRemoveFavorite(tile.item)
            }
            return UIMenu(children: [quantity, remove])
        }
    }
}

private final class SearchFavoriteTileButton: UIButton {
    let item: FoodItem
    let grams: Double
    weak var adapter: SearchTableAdapter?

    private let iconView = UIImageView()
    private let badgeView = UIView()
    private let badgePlus = UIImageView()
    private let nameLabel = UILabel()
    private var menuDelegate: SearchFavoriteMenuDelegate?
    private var isEmojiIcon = true
    private var isIconPending = false
    private var iconTask: Task<Void, Never>?

    init(item: FoodItem, grams: Double, adapter: SearchTableAdapter) {
        self.item = item
        self.grams = grams
        self.adapter = adapter
        super.init(frame: .zero)

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "Ajouter \(item.name), \(FoodRowView.formatInt(grams)) \(item.unitSymbol)"

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.isAccessibilityElement = false
        addSubview(iconView)

        badgeView.backgroundColor = SearchTableStyle.raised2Bg
        badgeView.layer.cornerRadius = 14
        badgeView.isUserInteractionEnabled = false
        badgePlus.image = SearchTableStyle.favoriteBadgePlus
        badgePlus.contentMode = .center
        badgePlus.isUserInteractionEnabled = false
        badgeView.addSubview(badgePlus)
        addSubview(badgeView)

        nameLabel.text = item.name
        nameLabel.font = SearchTableStyle.favoriteNameFont
        nameLabel.textColor = SearchTableStyle.textPrimary
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        nameLabel.isAccessibilityElement = false
        addSubview(nameLabel)

        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        let delegate = SearchFavoriteMenuDelegate(owner: self)
        menuDelegate = delegate
        addInteraction(UIContextMenuInteraction(delegate: delegate))
        loadIcon()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        iconTask?.cancel()
    }

    func refreshIconIfPending() {
        guard isIconPending else { return }
        loadIcon()
    }

    func refreshIcon() {
        loadIcon()
    }

    private func loadIcon() {
        iconTask?.cancel()
        iconTask = nil
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        let pixelSide = max(Int((36 * scale).rounded()), 1)
        switch SearchIconResolver.resolveSync(item: item, pixelSide: pixelSide) {
        case .emoji(let img):
            isIconPending = false
            isEmojiIcon = true
            iconView.image = img
        case .illustration(let img):
            isIconPending = false
            isEmojiIcon = false
            iconView.image = img
        case .pending(let foodId, let illustrationName, let searchName):
            isIconPending = true
            isEmojiIcon = true
            iconView.image = SearchIconResolver.genericImage
            iconTask = Task { @MainActor [weak self] in
                guard let resolved = await SearchIconResolver.resolveAsync(
                    foodId: foodId, illustrationName: illustrationName, searchName: searchName, pixelSide: pixelSide
                ) else { return }
                guard let self, !Task.isCancelled else { return }
                self.isIconPending = false
                self.isEmojiIcon = resolved.isEmoji
                self.iconView.image = resolved.0
                self.setNeedsLayout()
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Matches `SearchFavoriteTile`: 56x44 box centered in 92 pt width, 40 pt icon topLeading,
        // 28 pt "+" badge bottomTrailing offset (-2, 2), caption 3 pt below.
        let boxX: CGFloat = (92 - 56) * 0.5
        let side: CGFloat = isEmojiIcon ? 32 : 36
        let iconPad = (40 - side) * 0.5
        iconView.frame = CGRect(x: boxX + iconPad, y: iconPad, width: side, height: side)
        badgeView.frame = CGRect(x: boxX + 56 - 28 - 2, y: 44 - 28 + 2, width: 28, height: 28)
        badgePlus.frame = badgeView.bounds
        nameLabel.frame = CGRect(x: 2, y: 44 + 3, width: 88, height: 17)
    }

    @objc private func tapped() {
        adapter?.onLogFavorite(item, grams)
    }
}

private final class SearchAttributionCell: UITableViewCell {
    private let button = UIButton(type: .system)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = SearchTableStyle.raisedBg
        contentView.backgroundColor = SearchTableStyle.raisedBg
        separatorInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude)

        button.setTitle("Données : OpenNutrition (ODbL)", for: .normal)
        button.titleLabel?.font = SearchTableStyle.footerFont
        button.setTitleColor(SearchTableStyle.textTertiary, for: .normal)
        button.addTarget(self, action: #selector(openLink), for: .touchUpInside)
        contentView.addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = contentView.bounds
    }

    @objc private func openLink() {
        guard let url = URL(string: "https://www.opennutrition.app") else { return }
        UIApplication.shared.open(url)
    }
}

private final class SearchErrorCell: UITableViewCell {
    private let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = SearchTableStyle.raisedBg
        contentView.backgroundColor = SearchTableStyle.raisedBg
        separatorInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude)

        icon.tintColor = SearchTableStyle.overTarget
        icon.contentMode = .center
        contentView.addSubview(icon)

        titleLabel.text = "Base d'aliments indisponible"
        titleLabel.font = SearchTableStyle.headlineFont
        titleLabel.textColor = SearchTableStyle.textPrimary
        contentView.addSubview(titleLabel)

        bodyLabel.font = SearchTableStyle.captionFont
        bodyLabel.textColor = SearchTableStyle.textSecondary
        bodyLabel.numberOfLines = 3
        contentView.addSubview(bodyLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(message: String) {
        bodyLabel.text = message
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        icon.frame = CGRect(x: 16, y: 12, width: 32, height: 24)
        let textX: CGFloat = 16 + 32 + 12
        let textW = max(0, contentView.bounds.width - textX - 16)
        titleLabel.frame = CGRect(x: textX, y: 12, width: textW, height: 20)
        bodyLabel.frame = CGRect(x: textX, y: 34, width: textW, height: contentView.bounds.height - 42)
    }
}

private final class SearchEmptyHintCell: UITableViewCell {
    private let icon = UIImageView()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = SearchTableStyle.raisedBg
        contentView.backgroundColor = SearchTableStyle.raisedBg
        separatorInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude)

        let config = UIImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        icon.image = UIImage(systemName: "magnifyingglass", withConfiguration: config)
        icon.tintColor = SearchTableStyle.textTertiary
        icon.contentMode = .center
        contentView.addSubview(icon)

        titleLabel.text = "Recherchez un aliment"
        titleLabel.font = SearchTableStyle.headlineFont
        titleLabel.textColor = SearchTableStyle.textPrimary
        titleLabel.textAlignment = .center
        contentView.addSubview(titleLabel)

        bodyLabel.font = SearchTableStyle.countFont
        bodyLabel.textColor = SearchTableStyle.textSecondary
        bodyLabel.textAlignment = .center
        bodyLabel.numberOfLines = 3
        contentView.addSubview(bodyLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(message: String) {
        bodyLabel.text = message
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        icon.frame = CGRect(x: (w - 36) * 0.5, y: 24, width: 36, height: 32)
        titleLabel.frame = CGRect(x: 24, y: 64, width: w - 48, height: 20)
        bodyLabel.frame = CGRect(x: 24, y: 90, width: w - 48, height: 42)
    }
}

// MARK: - Native search field (typing never invalidates SwiftUI bodies)

/// `UITextField` with flexible intrinsic width so long queries never push sibling buttons off screen.
final class SearchFlexibleTextField: UITextField {
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 49)
    }
}

struct SearchTextFieldView: UIViewRepresentable {
    let onBind: (UITextField) -> Void
    let onTextChange: (String) -> Void
    let onFocusChange: (Bool) -> Void
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SearchFlexibleTextField {
        let field = SearchFlexibleTextField(frame: .zero)
        field.font = SearchTableStyle.searchFieldFont
        field.textColor = SearchTableStyle.textPrimary
        field.tintColor = SearchTableStyle.textPrimary
        field.attributedPlaceholder = NSAttributedString(
            string: "Rechercher un aliment",
            attributes: [
                .foregroundColor: SearchTableStyle.textTertiary,
                .font: SearchTableStyle.searchFieldFont,
            ]
        )
        field.accessibilityLabel = "Rechercher un aliment"
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.enablesReturnKeyAutomatically = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        onBind(field)
        return field
    }

    func updateUIView(_ uiView: SearchFlexibleTextField, context: Context) {
        context.coordinator.parent = self
        onBind(uiView)
        let enabled = context.environment.isEnabled
        if uiView.isEnabled != enabled {
            uiView.isEnabled = enabled
            if !enabled, uiView.isFirstResponder {
                uiView.resignFirstResponder()
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SearchTextFieldView

        init(_ parent: SearchTextFieldView) { self.parent = parent }

        @objc func textChanged(_ sender: UITextField) {
            parent.onTextChange(sender.text ?? "")
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.onFocusChange(true)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            parent.onFocusChange(false)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}
