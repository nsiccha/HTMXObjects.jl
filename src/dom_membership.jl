# Internal browser membership for selectors whose truth depends only on the
# element's own tag/class/attributes. Each consumer declares those attributes;
# selectors involving ancestors, siblings or pseudo-classes do not use it.
# Carry the helper with each standalone script as well as the page shell.
_dom_membership_script(body::AbstractString) = h.script(Raw(string(_dom_membership_text(), body)))
_dom_membership_text() = raw"""
(function () {
  if (window.__htmxoDomMembers) return;
  window.__htmxoDomMembers = function (selector, attributes) {
    var members = new Set(), snapshot = null;
    function update(el) {
      if (el.getRootNode() === document && el.matches(selector)) {
        members.add(el);
        snapshot = null; // An existing member may have moved.
      } else if (members.delete(el)) snapshot = null;
    }
    function scan(root) {
      if (root.nodeType !== 1) return;
      update(root);
      root.querySelectorAll(selector).forEach(update);
    }
    function changed(records) {
      var roots = new Set(), targets = new Set();
      records.forEach(function (record) {
        if (record.type === 'attributes') targets.add(record.target);
        else {
          record.addedNodes.forEach(function (node) { if (node.nodeType === 1) roots.add(node); });
          record.removedNodes.forEach(function (node) { if (node.nodeType === 1) roots.add(node); });
        }
      });
      // A parser or morph can announce both a parent and its children.
      // Scan the outer changed subtree once, rather than once per record.
      roots.forEach(function (root) {
        for (var parent = root.parentElement; parent; parent = parent.parentElement)
          if (roots.has(parent)) return;
        scan(root);
      });
      targets.forEach(update);
    }
    var observer = new MutationObserver(changed);
    observer.observe(document.documentElement, {
      childList: true, subtree: true, attributes: true, attributeFilter: attributes
    });
    scan(document.documentElement);
    return function () {
      // Callers can run synchronously after a swap, before observer delivery.
      changed(observer.takeRecords());
      if (snapshot) return snapshot;
      var result = Array.from(members);
      // Match querySelectorAll's document order, including moved elements.
      result.sort(function (a, b) { return a === b ? 0 :
        a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1; });
      return snapshot = result;
    };
  };
})();
"""
