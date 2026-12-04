import UIKit

// Small building blocks shared by every screen.

// Store URL lists in Keychain; migrate legacy preferences only after a verified write.
private enum SecureURLList {
    static func read(_ key: String) -> [String] {
        if let raw = Secrets.get("urls." + key), let data = raw.data(using: .utf8),
           let values = try? JSONDecoder().decode([String].self, from: data) { return values }
        let legacy = UserDefaults.standard.stringArray(forKey: key) ?? []
        if !legacy.isEmpty { write(key, legacy) }
        return legacy
    }
    static func write(_ key: String, _ values: [String]) {
        guard let data = try? JSONEncoder().encode(values), let raw = String(data: data, encoding: .utf8) else { return }
        if Secrets.storeVerified("urls." + key, raw) { UserDefaults.standard.removeObject(forKey: key) }
    }
}

enum Prefs {
    private static let d = UserDefaults.standard
    private static func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
    static var previews: Bool { get { bool("previews", true) } set { d.set(newValue, forKey: "previews") } }
    static var autoPiP: Bool { get { bool("autoPiP", true) } set { d.set(newValue, forKey: "autoPiP") } }
    static var dontMiss: Bool { get { bool("dontMiss", true) } set { d.set(newValue, forKey: "dontMiss") } }
    static var dataSaver: Bool { get { bool("dataSaver", true) } set { d.set(newValue, forKey: "dataSaver") } }
    static var liveScore: Bool { get { bool("liveScore", true) } set { d.set(newValue, forKey: "liveScore") } }
    static var fill: Bool { get { bool("fill", false) } set { d.set(newValue, forKey: "fill") } }
    static var tab: Int { get { d.integer(forKey: "tab") } set { d.set(newValue, forKey: "tab") } }
    static var connectionLimit: Int { get { max(1, min(4, d.object(forKey: "connectionLimit") as? Int ?? 4)) } set { d.set(max(1, min(4, newValue)), forKey: "connectionLimit") } }
    static var lastWatched: [String] { get { SecureURLList.read("lastWatched") } set { SecureURLList.write("lastWatched", newValue) } }
}

enum Favorites {
    static let changed = Notification.Name("favorites.changed")
    private static var urls: [String] = SecureURLList.read("favorites")
    static func has(_ c: Channel) -> Bool { urls.contains(c.url) }
    static func toggle(_ c: Channel) { has(c) ? urls.removeAll { $0 == c.url } : urls.append(c.url); save() }
    static func set(_ c: Channel, _ on: Bool) { if on != has(c) { toggle(c) } }
    static var list: [Channel] { urls.compactMap { u in Playlist.channels.first { $0.url == u } } }
    private static func save() { SecureURLList.write("favorites", urls); NotificationCenter.default.post(name: changed, object: nil) }
}

enum Haptic {
    static func tick() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func thump() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

func label(_ text: String = "", _ font: UIFont, _ color: UIColor = S.ink, lines: Int = 1) -> UILabel {
    let l = UILabel()
    l.text = text; l.font = font; l.textColor = color; l.numberOfLines = lines
    l.adjustsFontForContentSizeCategory = true
    return l
}

func hstack(_ v: [UIView], _ spacing: CGFloat = 8, align: UIStackView.Alignment = .center) -> UIStackView {
    let s = UIStackView(arrangedSubviews: v); s.axis = .horizontal; s.spacing = spacing; s.alignment = align; return s
}

func vstack(_ v: [UIView], _ spacing: CGFloat = 4, align: UIStackView.Alignment = .fill) -> UIStackView {
    let s = UIStackView(arrangedSubviews: v); s.axis = .vertical; s.spacing = spacing; s.alignment = align; return s
}

func section(_ text: String) -> UILabel {
    let l = label(text.uppercased(), S.font(12, .bold), S.dim)
    l.attributedText = NSAttributedString(string: text.uppercased(), attributes: [.kern: 1.0])
    return l
}

/// A rounded dark card holding a vertical stack.
class Card: UIView {
    let stack = vstack([], 10)
    init(padding: CGFloat = 14, radius: CGFloat = 18) {
        super.init(frame: .zero)
        backgroundColor = S.card; layer.cornerRadius = radius; layer.cornerCurve = .continuous
        layer.borderWidth = 1 / UIScreen.main.scale; layer.borderColor = S.line.cgColor
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding + 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding - 2)])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Pill button used for filter chips.
final class Chip: UIButton {
    var on = false { didSet { paint() } }
    var tap: (() -> Void)?
    init(_ title: String, on: Bool = false) {
        super.init(frame: .zero)
        var c = UIButton.Configuration.filled()
        c.title = title; c.cornerStyle = .capsule
        c.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = S.font(14, .semibold); return a }
        configuration = c
        self.on = on; paint()
        addAction(UIAction { [weak self] _ in self?.tap?() }, for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError() }
    private func paint() {
        configuration?.baseBackgroundColor = on ? S.accent : S.well
        configuration?.baseForegroundColor = on ? .white : S.ink
    }
}

/// Horizontally scrolling chip row.
final class ChipRow: UIScrollView {
    let stack = hstack([], 8)
    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor, constant: -16),
            stack.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ chips: [Chip]) { stack.arrangedSubviews.forEach { $0.removeFromSuperview() }; chips.forEach { stack.addArrangedSubview($0) } }
}

/// Thin progress bar.
final class Bar: UIView {
    private let fillView = UIView()
    private var w: NSLayoutConstraint?
    init(_ color: UIColor, height: CGFloat = 4) {
        super.init(frame: .zero)
        backgroundColor = UIColor(argb: 0xFF2A3140); layer.cornerRadius = height / 2
        fillView.backgroundColor = color; fillView.layer.cornerRadius = height / 2
        fillView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fillView)
        heightAnchor.constraint(equalToConstant: height).isActive = true
        NSLayoutConstraint.activate([fillView.leadingAnchor.constraint(equalTo: leadingAnchor), fillView.topAnchor.constraint(equalTo: topAnchor),
                                     fillView.bottomAnchor.constraint(equalTo: bottomAnchor)])
        set(0)
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ f: Double, color: UIColor? = nil) {
        if let color { fillView.backgroundColor = color }
        w?.isActive = false
        w = fillView.widthAnchor.constraint(equalTo: widthAnchor, multiplier: CGFloat(max(0.001, min(1, f))))
        w?.isActive = true
    }
}

/// Logo in a rounded box, falling back to text.
final class Logo: UIView {
    private let img = UIImageView(), text = UILabel()
    init(size: CGSize, round: Bool = false) {
        super.init(frame: .zero)
        backgroundColor = UIColor(argb: 0xFF24262C)
        layer.cornerRadius = round ? min(size.width, size.height) / 2 : 8; clipsToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
        img.contentMode = .scaleAspectFit
        text.font = S.font(11, .heavy); text.textColor = S.ink; text.textAlignment = .center; text.adjustsFontSizeToFitWidth = true
        for v in [img, text] {
            v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), v.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                                         v.topAnchor.constraint(equalTo: topAnchor, constant: 3), v.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)])
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ url: String?, fallback: String) {
        let i = Images.get(url)
        img.image = i; text.isHidden = i != nil
        text.text = Logo.monogram(fallback)
    }
}

extension Logo {
    /// Short stand-in when there's no logo: "Slate Sports 1" → "SS1", "Nature HD" → "NHD", "BOS" → "BOS".
    static func monogram(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count > 1 else { return String(name.prefix(4)).uppercased() }
        let m = words.prefix(4).map { w -> String in
            if w.allSatisfy(\.isNumber) { return w }
            if w.count <= 3 && w == w.uppercased() { return w }
            return String(w.prefix(1))
        }.joined()
        return String(m.prefix(5)).uppercased()
    }
}

/// Tag like LIVE / WON.
func pill(_ text: String, fg: UIColor, bg: UIColor) -> UILabel {
    let l = PaddedLabel(); l.text = text; l.font = S.font(11, .heavy); l.textColor = fg; l.backgroundColor = bg
    l.layer.cornerRadius = 5; l.clipsToBounds = true
    l.setContentHuggingPriority(.required, for: .horizontal)
    return l
}

final class PaddedLabel: UILabel {
    var inset = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize; return CGSize(width: s.width + inset.left + inset.right, height: s.height + inset.top + inset.bottom)
    }
}

/// Plain row button that highlights on touch.
final class RowButton: UIControl {
    var tap: (() -> Void)?
    init(_ content: UIView, insets: UIEdgeInsets = UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)) {
        super.init(frame: .zero)
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: insets.top), content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left), content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44)])
        addAction(UIAction { [weak self] _ in self?.tap?() }, for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isHighlighted: Bool { didSet { backgroundColor = isHighlighted ? S.cardHi : .clear } }
}

func divider() -> UIView {
    let v = UIView(); v.backgroundColor = S.line
    v.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
    return v
}

func icon(_ name: String, _ size: CGFloat = 18, _ weight: UIImage.SymbolWeight = .semibold) -> UIImage? {
    UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: weight))
}

/// Round translucent button over video.
func glassButton(_ symbol: String, _ label: String, size: CGFloat = 40) -> UIButton {
    var c = UIButton.Configuration.filled()
    c.image = icon(symbol, size * 0.42); c.cornerStyle = .capsule
    c.baseBackgroundColor = UIColor.black.withAlphaComponent(0.5); c.baseForegroundColor = .white
    let b = UIButton(configuration: c)
    b.accessibilityLabel = label
    b.translatesAutoresizingMaskIntoConstraints = false
    b.widthAnchor.constraint(equalToConstant: size).isActive = true
    b.heightAnchor.constraint(equalToConstant: size).isActive = true
    return b
}

/// Scrolling page base: a vertical stack inside a scroll view, with a large title.
class PageVC: UIViewController {
    let scroll = UIScrollView()
    let stack = vstack([], 10)
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = S.bg
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll); scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16)])
    }
    func clear() { stack.arrangedSubviews.forEach { $0.removeFromSuperview() } }
    func gap(_ h: CGFloat) { let v = UIView(); v.heightAnchor.constraint(equalToConstant: h).isActive = true; stack.addArrangedSubview(v) }
    /// Full-bleed view (chip rows) inside the padded stack.
    func bleed(_ v: UIView, height: CGFloat) {
        let holder = UIView(); holder.heightAnchor.constraint(equalToConstant: height).isActive = true
        v.translatesAutoresizingMaskIntoConstraints = false; holder.addSubview(v)
        NSLayoutConstraint.activate([v.topAnchor.constraint(equalTo: holder.topAnchor), v.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
                                     v.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: -16), v.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: 16)])
        stack.addArrangedSubview(holder)
    }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
}

extension Game {
    var key: String { Scores.norm(away) + "|" + Scores.norm(home) + "|\(start)" }
    var awayShort: String { match?.away.abbr.isEmpty == false ? match!.away.abbr : String(away.prefix(3)).uppercased() }
    var homeShort: String { match?.home.abbr.isEmpty == false ? match!.home.abbr : String(home.prefix(3)).uppercased() }
    var scoreLine: String? {
        guard let m = match, m.live || m.done, !m.away.score.isEmpty else { return nil }
        return "\(awayShort) \(m.away.score) – \(m.home.score) \(homeShort)"
    }
    var statusText: String {
        if let m = match, m.live || m.done { return m.detail }
        return live(nowMs()) ? "Live" : timeText(kickoff)
    }
    var nickAway: String { match?.away.name ?? away }
    var nickHome: String { match?.home.name ?? home }
}
