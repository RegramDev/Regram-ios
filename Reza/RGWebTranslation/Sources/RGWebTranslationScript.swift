// MARK: Regram — reversible text-node translation, isolated from website scripts on iOS 14+.
import Foundation

public enum RGWebTranslationScript {
    public static let collect = #"""
    (() => {
        if (!document.body) return [];
        const previous = window.__rezaTranslation;
        if (previous) previous.restore();
        const items = [];
        const parentAllowed = new WeakMap();
        function isVisibleParent(parent) {
            if (!parent) return false;
            const cached = parentAllowed.get(parent);
            if (cached !== undefined) return cached;
            let allowed = false;
            if (!parent.closest('script,style,noscript,pre,code,textarea,input,select,option,svg,canvas,[contenteditable],[translate="no"],[hidden]') && parent.getClientRects().length) {
                const style = getComputedStyle(parent);
                allowed = style.display !== 'none' && style.visibility !== 'hidden';
            }
            parentAllowed.set(parent, allowed);
            return allowed;
        }
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        let node;
        while ((node = walker.nextNode())) {
            const parent = node.parentElement;
            if (!isVisibleParent(parent)) continue;
            const text = node.nodeValue;
            if (!text || !text.trim() || !/[^\s\d\p{P}\p{S}]/u.test(text)) continue;
            items.push({node, original: text, translated: null});
        }
        window.__rezaTranslation = {
            items,
            restore() {
                for (const item of this.items) {
                    if (item.node.isConnected && item.translated !== null && item.node.nodeValue === item.translated) item.node.nodeValue = item.original;
                }
                this.items = [];
            },
            apply(index, text) {
                const item = this.items[index];
                if (!item || !item.node.isConnected || item.node.nodeValue !== item.original) return;
                const leadMatch = item.original.match(/^\s*/);
                const trailMatch = item.original.match(/\s*$/);
                const applied = (leadMatch ? leadMatch[0] : '') + String(text).trim() + (trailMatch ? trailMatch[0] : '');
                item.node.nodeValue = applied;
                item.translated = applied;
            }
        };
        return items.map(item => item.original);
    })()
    """#
    public static let restore = "window.__rezaTranslation && window.__rezaTranslation.restore()"

    public static func apply(index: Int, translation: String) -> String? {
        guard index >= 0, let data = try? JSONSerialization.data(withJSONObject: [translation]), let json = String(data: data, encoding: .utf8) else { return nil }
        return "window.__rezaTranslation && window.__rezaTranslation.apply(\(index), \(json)[0])"
    }
}
