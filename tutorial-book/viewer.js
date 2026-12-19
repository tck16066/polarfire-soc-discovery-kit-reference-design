// Repo file viewer with line-number highlighting
// Intercepts clicks on links to repo/ files and renders them with syntax highlighting

(function() {
  'use strict';

  // Simple Tcl syntax highlighting
  function highlightTcl(text) {
    const lines = text.split('\n');
    return lines.map((line, idx) => {
      const lineNum = idx + 1;
      let highlighted = line
        // Comments
        .replace(/(#.*?)$/gm, '<span class="tcl-comment">$1</span>')
        // Strings
        .replace(/("(?:[^"\\]|\\.)*")/g, '<span class="tcl-string">$1</span>')
        // Tcl commands (keywords at start of line or after backslash)
        .replace(/^(\s*)(sd_\w+|create_and_configure_core|auto_promote_pad_pins|save_smartdesign|generate_component)/gm, 
          '$1<span class="tcl-keyword">$2</span>')
        // Parameters and values
        .replace(/(-\w+)\s+/g, '<span class="tcl-flag">$1</span> ')
        // Variables
        .replace(/(\$\{\w+\})/g, '<span class="tcl-var">$1</span>')
        // Numbers
        .replace(/\b(0x[0-9a-fA-F]+|\d+)\b/g, '<span class="tcl-number">$1</span>');
      
      return `<div class="line" id="L${lineNum}"><span class="linenum">${lineNum}</span><span class="code">${highlighted || '&nbsp;'}</span></div>`;
    }).join('');
  }

  // Device tree syntax highlighting
  function highlightDts(text) {
    const lines = text.split('\n');
    return lines.map((line, idx) => {
      const lineNum = idx + 1;
      let highlighted = escapeHtml(line)
        // C-style comments
        .replace(/(\/\*.*?\*\/)/g, '<span class="dts-comment">$1</span>')
        // Line comments
        .replace(/(\/\/.*$)/gm, '<span class="dts-comment">$1</span>')
        // Strings
        .replace(/("(?:[^"\\]|\\.)*")/g, '<span class="dts-string">$1</span>')
        // Cell arrays <...>
        .replace(/(&lt;[^&]*?&gt;)/g, '<span class="dts-cell">$1</span>')
        // Labels (word followed by colon)
        .replace(/^(\s*)(\w+):/gm, '$1<span class="dts-label">$2</span>:')
        // Node names with @address
        .replace(/(\w[\w-]*)(@[\w.-]+)/g, '<span class="dts-node">$1</span><span class="dts-addr">$2</span>')
        // Properties (word = )
        .replace(/^(\s*)([\w#,-]+)(\s*=)/gm, '$1<span class="dts-prop">$2</span>$3')
        // Numbers (hex and decimal)
        .replace(/\b(0x[0-9a-fA-F]+|\d+)\b/g, '<span class="dts-number">$1</span>');
      
      return `<div class="line" id="L${lineNum}"><span class="linenum">${lineNum}</span><span class="code">${highlighted || '&nbsp;'}</span></div>`;
    }).join('');
  }

  // Detect file type by extension
  function detectLanguage(filename) {
    if (filename.endsWith('.tcl')) return 'tcl';
    if (filename.endsWith('.v') || filename.endsWith('.sv')) return 'verilog';
    if (filename.endsWith('.dts') || filename.endsWith('.dtsi')) return 'dts';
    return 'text';
  }

  // Render file content
  function renderFile(content, filename) {
    const lang = detectLanguage(filename);
    if (lang === 'tcl') {
      return highlightTcl(content);
    }
    if (lang === 'dts') {
      return highlightDts(content);
    }
    // Fallback: plain text with line numbers
    const lines = content.split('\n');
    return lines.map((line, idx) => {
      const lineNum = idx + 1;
      return `<div class="line" id="L${lineNum}"><span class="linenum">${lineNum}</span><span class="code">${escapeHtml(line) || '&nbsp;'}</span></div>`;
    }).join('');
  }

  function escapeHtml(text) {
    const div = document.createElement('div');
    div.textContent = text;
    return div.innerHTML;
  }

  // Fetch and display file
  async function viewFile(path, lineNum) {
    try {
      const response = await fetch(path);
      if (!response.ok) throw new Error(`HTTP ${response.status}: ${response.statusText}`);
      const content = await response.text();
      const filename = path.split('/').pop();
      
      // Create viewer UI
      const viewer = document.createElement('div');
      viewer.id = 'file-viewer';
      viewer.innerHTML = `
        <div class="viewer-header">
          <div class="viewer-title">
            <span class="viewer-filename">${filename}</span>
            <span class="viewer-path">${path}</span>
          </div>
          <button class="viewer-close" onclick="closeViewer()">✕ Close</button>
        </div>
        <div class="viewer-content">${renderFile(content, filename)}</div>
      `;
      
      // Add to page
      document.body.appendChild(viewer);
      document.body.classList.add('viewer-open');
      
      // Scroll to line if specified
      if (lineNum) {
        const lineEl = document.getElementById(`L${lineNum}`);
        if (lineEl) {
          lineEl.scrollIntoView({ behavior: 'smooth', block: 'center' });
          lineEl.classList.add('highlight');
          setTimeout(() => lineEl.classList.remove('highlight'), 3000);
        }
      }
    } catch (error) {
      alert(`Failed to load file: ${error.message}`);
    }
  }

  // Close viewer
  window.closeViewer = function() {
    const viewer = document.getElementById('file-viewer');
    if (viewer) viewer.remove();
    document.body.classList.remove('viewer-open');
  };

  // Intercept clicks on repo/kernel-dts links
  document.addEventListener('click', (e) => {
    const link = e.target.closest('a[href^="repo/"], a[href^="kernel-dts/"]');
    if (!link) return;
    
    e.preventDefault();
    const href = link.getAttribute('href');
    const [path, hash] = href.split('#');
    const lineNum = hash && hash.startsWith('L') ? parseInt(hash.substring(1)) : null;
    
    viewFile(path, lineNum);
  });

  // Close on Escape key
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') closeViewer();
  });
})();