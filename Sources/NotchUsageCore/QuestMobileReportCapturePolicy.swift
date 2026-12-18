/// QuestMobile's recommended reports are siblings of the article. Keep the
/// extractor inside the detail body and read metadata from its own header.
public enum QuestMobileReportCapturePolicy {
    public static let bodySelector = "app-newest-detail .report .cont > .text"

    /// The template uses h4 for prose, numbered subheadings and groups of charts.
    /// Normalize only the detached copy so the ordinary block walker can preserve
    /// inline links and multiple images in their original reading order.
    public static let prepareBodyJavaScript = """
    (root, clone) => {
      if (!root.matches('\(bodySelector)')) return null;
      const header = root.parentElement.querySelector(':scope > .title');
      const read = selector => header?.querySelector(selector)?.textContent.trim() || '';
      const summary = root.querySelector(':scope > .daoyu')?.textContent.trim() || '';
      for (const block of clone.querySelectorAll(':scope > .daoyu, h3, h4')) {
        const tag = block.matches('h3') ? 'h1'
          : block.matches('h4') && /^\\s*\\d+、/.test(block.textContent) ? 'h2' : 'p';
        const replacement = clone.ownerDocument.createElement(tag);
        replacement.append(...block.childNodes);
        block.replaceWith(replacement);
      }
      return {
        title: read('h1'),
        author: read('.dataAndsource .source').replace(/^来源\\s*[:：]\\s*/, ''),
        publishedAt: read('.dataAndsource .data'),
        summary
      };
    }
    """
}
