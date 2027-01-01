"""
SHAMIIT Unified Collaborative Workspace Views (Google Workspace & MS 365 Style)
Provides responsive, high-fidelity collaborative studios for:
  1. Documents (DOCX / DOC / TXT / MD / RTF) - Word / Google Docs Studio
  2. Presentations (PPTX / PPT) - PowerPoint / Google Slides Studio
  3. Media / Images (PNG / JPG / WEBP / GIF) - Drive Media Studio
  4. PDF Documents - Drive PDF Studio with Comments, History & Sharing
  5. Spreadsheets (XLSX / XLS / CSV / TSV) - Excel / Google Sheets Studio
"""
import html as _html
import json
import urllib.parse
from typing import Any, Dict

BRAND_NAME = "EduSHAMIIT"

# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
# SHARED GOOGLE WORKSPACE / MS365 CHROME (THEME, DRAWERS, COMMENTS, SHARE)
# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

_SHARED_WORKSPACE_CSS = """
    :root {
      --bg-page: #F1F5F9;
      --bg-panel: #FFFFFF;
      --bg-subtle: #F8FAFC;
      --bg-hover: #F1F5F9;
      --border-color: #E2E8F0;
      --text-primary: #0F172A;
      --text-secondary: #64748B;
      --primary: #2563EB;
      --primary-hover: #1D4ED8;
      --primary-soft: rgba(37, 99, 235, 0.10);
      --emerald: #10B981;
      --amber: #F59E0B;
      --rose: #E11D48;
      --cell-selected: rgba(37, 99, 235, 0.12);
      --font-main: 'Plus Jakarta Sans', system-ui, -apple-system, sans-serif;
      --font-mono: 'JetBrains Mono', monospace;
      --shadow-sm: 0 1px 2px rgba(15, 23, 42, 0.05);
      --shadow-lg: 0 12px 32px rgba(15, 23, 42, 0.14);
    }
    html[data-theme="dark"] {
      --bg-page: #0B1120;
      --bg-panel: #1E293B;
      --bg-subtle: #0F172A;
      --bg-hover: rgba(255, 255, 255, 0.06);
      --border-color: #334155;
      --text-primary: #F8FAFC;
      --text-secondary: #94A3B8;
      --primary: #3B82F6;
      --primary-hover: #2563EB;
      --primary-soft: rgba(59, 130, 246, 0.18);
      --cell-selected: rgba(59, 130, 246, 0.25);
      --shadow-sm: 0 1px 2px rgba(0, 0, 0, 0.35);
      --shadow-lg: 0 16px 40px rgba(0, 0, 0, 0.55);
    }
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      font-family: var(--font-main);
      background-color: var(--bg-page);
      color: var(--text-primary);
      height: 100vh;
      overflow: hidden;
      display: flex;
      flex-direction: column;
    }
    .editor-header {
      background: var(--bg-panel);
      border-bottom: 1px solid var(--border-color);
      padding: 8px 16px;
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      flex-shrink: 0;
      z-index: 100;
      box-shadow: var(--shadow-sm);
    }
    .header-left { display: flex; align-items: center; gap: 11px; min-width: 0; }
    .brand-icon {
      width: 36px; height: 36px;
      border-radius: 9px;
      display: flex; align-items: center; justify-content: center;
      color: #fff; font-size: 16px; font-weight: 800;
      flex-shrink: 0;
    }
    .doc-meta { display: flex; flex-direction: column; min-width: 0; }
    .doc-title-row { display: flex; align-items: center; gap: 7px; flex-wrap: nowrap; }
    .doc-title {
      font-size: 14.5px; font-weight: 800; color: var(--text-primary);
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 340px;
    }
    .badge-type {
      font-size: 10px; font-weight: 800; padding: 2px 6px; border-radius: 4px;
      text-transform: uppercase; letter-spacing: 0.4px;
    }
    .badge-ver {
      font-size: 10.5px; font-weight: 700; color: var(--text-secondary);
      background: var(--bg-subtle); padding: 2px 7px; border-radius: 10px;
      border: 1px solid var(--border-color);
    }
    .badge-role {
      font-size: 10.5px; font-weight: 700; padding: 2px 8px; border-radius: 10px;
      background: var(--primary-soft); color: var(--primary);
      border: 1px solid rgba(37, 99, 235, 0.25);
    }
    .save-status {
      font-size: 11px; color: var(--text-secondary);
      display: flex; align-items: center; gap: 6px; margin-top: 2px;
    }
    .status-dot { width: 7px; height: 7px; border-radius: 50%; background: var(--emerald); }
    .status-dot.dirty { background: var(--amber); animation: pulseDot 1.2s infinite; }
    @keyframes pulseDot { 0%,100% { opacity: 1; } 50% { opacity: 0.4; } }

    .header-right { display: flex; align-items: center; gap: 7px; flex-shrink: 0; flex-wrap: wrap; }
    .collab-group { display: flex; align-items: center; margin-right: 4px; }
    .collab-avatar {
      width: 28px; height: 28px; border-radius: 50%;
      display: flex; align-items: center; justify-content: center;
      font-size: 11px; font-weight: 800; color: #fff;
      border: 2px solid var(--bg-panel); margin-left: -7px;
      cursor: pointer; transition: transform 0.15s;
    }
    .collab-avatar:first-child { margin-left: 0; }
    .collab-avatar:hover { transform: translateY(-2px); z-index: 10; }
    .online-pill {
      display: flex; align-items: center; gap: 5px;
      background: rgba(16, 185, 129, 0.12);
      border: 1px solid rgba(16, 185, 129, 0.28);
      padding: 4px 9px; border-radius: 16px;
      font-size: 11px; font-weight: 700; color: #059669;
    }
    html[data-theme="dark"] .online-pill { color: #34D399; }

    .btn {
      padding: 6px 11px; border-radius: 8px; font-size: 12px; font-weight: 600;
      cursor: pointer; border: 1px solid var(--border-color);
      background: var(--bg-panel); color: var(--text-primary);
      display: inline-flex; align-items: center; gap: 5px;
      transition: all 0.15s; white-space: nowrap;
    }
    .btn:hover { background: var(--bg-hover); border-color: var(--primary); }
    .btn.active-btn { background: var(--primary-soft); color: var(--primary); border-color: var(--primary); }
    .btn-primary {
      background: var(--primary); border-color: var(--primary); color: #fff;
      box-shadow: 0 2px 8px rgba(37, 99, 235, 0.25);
    }
    .btn-primary:hover { background: var(--primary-hover); color: #fff; }
    .btn-sm { padding: 4px 9px; font-size: 11px; border-radius: 6px; }
    .badge-pill {
      background: var(--primary); color: #fff; font-size: 10px; font-weight: 800;
      padding: 0 5px; border-radius: 9px; min-width: 16px; text-align: center;
    }

    .toolbar {
      background: var(--bg-panel);
      border-bottom: 1px solid var(--border-color);
      padding: 5px 14px;
      display: flex; align-items: center; gap: 4px;
      flex-shrink: 0; flex-wrap: wrap;
    }
    .tool-btn {
      min-width: 28px; height: 28px; padding: 0 7px; border-radius: 6px;
      background: transparent; border: 1px solid transparent; color: var(--text-primary);
      font-size: 12px; font-weight: 600; cursor: pointer;
      display: inline-flex; align-items: center; justify-content: center; gap: 4px;
    }
    .tool-btn:hover { background: var(--bg-hover); border-color: var(--border-color); }
    .tool-btn.active { background: var(--primary-soft); color: var(--primary); }
    .tool-divider { width: 1px; height: 18px; background: var(--border-color); margin: 0 4px; }
    .tool-select {
      background: var(--bg-subtle); border: 1px solid var(--border-color);
      color: var(--text-primary); border-radius: 6px; padding: 3px 7px;
      font-size: 12px; font-weight: 600; outline: none; cursor: pointer; height: 28px;
    }
    .tool-color {
      width: 26px; height: 26px; padding: 2px; border-radius: 6px;
      border: 1px solid var(--border-color); background: var(--bg-subtle); cursor: pointer;
    }

    /* Collapsible Right Workspace Drawer */
    .workspace-shell { flex: 1; display: flex; min-height: 0; overflow: hidden; position: relative; }
    .workspace-main { flex: 1; display: flex; flex-direction: column; min-width: 0; min-height: 0; overflow: hidden; }
    .side-drawer {
      width: 340px; max-width: 92vw; flex-shrink: 0;
      background: var(--bg-panel); border-left: 1px solid var(--border-color);
      display: none; flex-direction: column; min-height: 0; z-index: 90;
    }
    .side-drawer.open { display: flex; }
    .drawer-header {
      padding: 12px 14px; border-bottom: 1px solid var(--border-color);
      display: flex; align-items: center; justify-content: space-between;
      font-size: 13px; font-weight: 800;
    }
    .drawer-body { flex: 1; overflow-y: auto; padding: 12px 14px; display: flex; flex-direction: column; gap: 10px; }
    .drawer-card {
      background: var(--bg-subtle); border: 1px solid var(--border-color);
      border-radius: 10px; padding: 10px 12px; font-size: 12.5px;
    }
    .drawer-card.resolved { opacity: 0.68; }
    .comment-quote {
      border-left: 3px solid var(--amber); padding: 3px 8px; margin: 6px 0;
      font-size: 11.5px; color: var(--text-secondary); background: rgba(245, 158, 11, 0.08);
      border-radius: 0 4px 4px 0;
    }
    .drawer-input {
      width: 100%; background: var(--bg-panel); border: 1px solid var(--border-color);
      color: var(--text-primary); border-radius: 8px; padding: 8px 10px;
      font-size: 12.5px; font-family: inherit; outline: none; resize: vertical;
    }
    .drawer-input:focus { border-color: var(--primary); }
    .info-row {
      display: flex; justify-content: space-between; gap: 10px; padding: 7px 0;
      border-bottom: 1px solid var(--border-color); font-size: 12px;
    }
    .info-row:last-child { border-bottom: none; }
    .info-label { color: var(--text-secondary); font-weight: 600; }
    .info-val { color: var(--text-primary); font-weight: 700; text-align: right; word-break: break-word; }

    /* Google Drive Share Modal */
    .ws-modal-backdrop {
      display: none; position: fixed; inset: 0; background: rgba(15, 23, 42, 0.55);
      backdrop-filter: blur(3px); z-index: 9000; align-items: center; justify-content: center; padding: 16px;
    }
    .ws-modal-backdrop.open { display: flex; }
    .ws-modal {
      width: min(520px, 100%); background: var(--bg-panel); border: 1px solid var(--border-color);
      border-radius: 14px; box-shadow: var(--shadow-lg); overflow: hidden;
    }
    .ws-modal-head {
      padding: 14px 18px; border-bottom: 1px solid var(--border-color);
      display: flex; align-items: center; justify-content: space-between; font-weight: 800; font-size: 15px;
    }
    .ws-modal-body { padding: 16px 18px; display: flex; flex-direction: column; gap: 12px; max-height: 75vh; overflow-y: auto; }

    /* Floating Find & Replace Bar */
    .find-bar {
      display: none; position: fixed; top: 96px; right: 24px; z-index: 500;
      background: var(--bg-panel); border: 1px solid var(--border-color);
      border-radius: 10px; padding: 10px 12px; box-shadow: var(--shadow-lg);
      gap: 6px; flex-direction: column; width: 310px;
    }
    .find-bar.open { display: flex; }

    .status-bar {
      background: var(--bg-panel); border-top: 1px solid var(--border-color);
      padding: 5px 16px; font-size: 11px; color: var(--text-secondary);
      display: flex; align-items: center; justify-content: space-between; flex-shrink: 0; gap: 12px;
    }
    .toast {
      position: fixed; bottom: 38px; right: 20px;
      background: #0F172A; color: #FFFFFF; border: 1px solid #334155;
      padding: 10px 16px; border-radius: 10px; font-size: 12.5px; font-weight: 600;
      display: flex; align-items: center; gap: 8px; box-shadow: var(--shadow-lg);
      transform: translateY(80px); opacity: 0; pointer-events: none; transition: all 0.25s ease; z-index: 9999;
    }
    .toast.show { transform: translateY(0); opacity: 1; }
"""


def _shared_header_actions_buttons(can_edit: bool = True) -> str:
    return """
      <button class="btn" id="btn-theme" onclick="toggleWorkspaceTheme()" title="Toggle Light / Dark Chrome">â˜€ï¸</button>
      <button class="btn" id="btn-drawer-comments" onclick="toggleSideDrawer('comments')" title="Comments">ðŸ’¬ <span class="badge-pill" id="comments-badge" style="display:none;">0</span></button>
      <button class="btn" id="btn-drawer-history" onclick="toggleSideDrawer('history')" title="Version History">ðŸ•˜ History</button>
      <button class="btn" id="btn-drawer-info" onclick="toggleSideDrawer('info')" title="File Details">â„¹ï¸</button>
      <button class="btn" onclick="openShareModal()" title="Share &amp; Permissions">ðŸ”— Share</button>
    """


def _shared_drawers_and_modal_html(safe_title: str, can_comment: bool = True, can_edit: bool = True, is_owner: bool = False) -> str:
    composer_html = """
        <div class="drawer-card" style="display:flex; flex-direction:column; gap:8px;">
          <div id="comment-quote-preview" class="comment-quote" style="display:none;"></div>
          <textarea id="comment-input" class="drawer-input" rows="2" placeholder="Write a comment or feedback..."></textarea>
          <div style="display:flex; justify-content:space-between; align-items:center; gap:6px;">
            <button class="btn btn-sm" type="button" onclick="attachSelectedQuote()">â Quote Selection</button>
            <button class="btn btn-primary btn-sm" type="button" onclick="submitComment()">Post Comment</button>
          </div>
        </div>
    """ if can_comment else '<div class="drawer-card" style="color:var(--text-secondary);">ðŸ‘ï¸ View-only access cannot post comments.</div>'

    share_create_html = """
        <div class="drawer-card" style="display:flex; flex-direction:column; gap:8px;">
          <div style="font-weight:700; font-size:12.5px;">Create / Send Share Link</div>
          <input id="share-target-email" class="drawer-input" type="text" placeholder="Optional: recipient email or leave blank for Anyone with link" />
          <div style="display:flex; gap:8px; align-items:center;">
            <select id="share-perm-select" class="tool-select" style="flex:1;">
              <option value="Viewer">Viewer (Can View &amp; Download)</option>
              <option value="Commenter">Commenter (Can View &amp; Comment)</option>
              <option value="Editor">Editor (Full Collaborative Edit)</option>
            </select>
            <button class="btn btn-primary" type="button" onclick="createNewShare()">âž• Generate Link</button>
          </div>
        </div>
    """ if (can_edit or is_owner) else '<div class="drawer-card" style="color:var(--text-secondary);">You can copy the link below to open this document with your existing access.</div>'

    return f"""
    <!-- Collapsible Right Side Drawer -->
    <aside class="side-drawer" id="side-drawer">
      <div class="drawer-header">
        <span id="drawer-title">Comments</span>
        <button class="btn btn-sm" onclick="closeSideDrawer()">âœ•</button>
      </div>
      <div class="drawer-body" id="drawer-pane-comments" style="display:none;">
        {composer_html}
        <div id="comments-list" style="display:flex; flex-direction:column; gap:8px;">
          <div style="color:var(--text-secondary); font-size:12px;">Loading comments...</div>
        </div>
      </div>
      <div class="drawer-body" id="drawer-pane-history" style="display:none;">
        <div id="versions-list" style="display:flex; flex-direction:column; gap:8px;">
          <div style="color:var(--text-secondary); font-size:12px;">Loading version history...</div>
        </div>
      </div>
      <div class="drawer-body" id="drawer-pane-info" style="display:none;">
        <div class="drawer-card" id="doc-info-card">
          <div style="color:var(--text-secondary); font-size:12px;">Loading details...</div>
        </div>
      </div>
    </aside>

    <!-- Google Drive Style Share Modal -->
    <div class="ws-modal-backdrop" id="share-modal" onclick="if(event.target===this) closeShareModal()">
      <div class="ws-modal">
        <div class="ws-modal-head">
          <span>ðŸ”— Share â€œ{safe_title}â€</span>
          <button class="btn btn-sm" onclick="closeShareModal()">âœ•</button>
        </div>
        <div class="ws-modal-body">
          <div style="display:flex; gap:8px; align-items:center;">
            <input id="direct-link-input" class="drawer-input" type="text" readonly style="font-size:11.5px; font-family:var(--font-mono);" />
            <button class="btn btn-primary" type="button" onclick="copyCollabLink()">Copy Link</button>
          </div>
          {share_create_html}
          <div>
            <div style="font-weight:700; font-size:12px; color:var(--text-secondary); margin-bottom:6px;">Active Access &amp; Shared Links</div>
            <div id="shares-list" style="display:flex; flex-direction:column; gap:6px;">
              <div style="color:var(--text-secondary); font-size:12px;">Loading access list...</div>
            </div>
          </div>
        </div>
      </div>
    </div>

    <div class="toast" id="toast"><span id="toast-message">Ready</span></div>
    """


def _shared_workspace_js(can_edit: bool = True, access_level: str = "editor") -> str:
    return """
    // â”€â”€â”€ Shared Light/Dark Theme, Toast, Drawers & Share Modal â”€â”€â”€
    (function initTheme() {
      const saved = localStorage.getItem('shamiit_editor_theme') || 'light';
      document.documentElement.setAttribute('data-theme', saved);
      const b = document.getElementById('btn-theme');
      if (b) b.innerText = saved === 'dark' ? 'â˜€ï¸' : 'ðŸŒ™';
    })();

    function toggleWorkspaceTheme() {
      const cur = document.documentElement.getAttribute('data-theme') || 'light';
      const next = cur === 'dark' ? 'light' : 'dark';
      document.documentElement.setAttribute('data-theme', next);
      localStorage.setItem('shamiit_editor_theme', next);
      const b = document.getElementById('btn-theme');
      if (b) b.innerText = next === 'dark' ? 'â˜€ï¸' : 'ðŸŒ™';
    }

    function showToast(msg) {
      const t = document.getElementById('toast');
      const m = document.getElementById('toast-message');
      if (m) m.innerText = msg;
      if (t) {
        t.className = 'toast show';
        setTimeout(() => { t.className = 'toast'; }, 3000);
      }
    }

    function escWS(str) {
      return String(str || '').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
    }

    let activeDrawerTab = null;
    let pendingQuoteText = '';

    function closeSideDrawer() {
      const d = document.getElementById('side-drawer');
      if (d) d.classList.remove('open');
      ['comments', 'history', 'info'].forEach(k => {
        const b = document.getElementById('btn-drawer-' + k);
        if (b) b.classList.remove('active-btn');
      });
      activeDrawerTab = null;
    }

    function toggleSideDrawer(tab) {
      const d = document.getElementById('side-drawer');
      if (!d) return;
      if (activeDrawerTab === tab && d.classList.contains('open')) {
        closeSideDrawer();
        return;
      }
      activeDrawerTab = tab;
      d.classList.add('open');
      const titles = { comments: 'ðŸ’¬ Comments & Feedback', history: 'ðŸ•˜ Version History', info: 'â„¹ï¸ Document Details' };
      const dt = document.getElementById('drawer-title');
      if (dt) dt.innerText = titles[tab] || tab;
      ['comments', 'history', 'info'].forEach(k => {
        const pane = document.getElementById('drawer-pane-' + k);
        const btn = document.getElementById('btn-drawer-' + k);
        if (pane) pane.style.display = (k === tab) ? 'flex' : 'none';
        if (btn) btn.classList.toggle('active-btn', k === tab);
      });
      if (tab === 'comments') loadComments();
      else if (tab === 'history') loadVersions();
      else if (tab === 'info') loadDocInfo();
    }

    function attachSelectedQuote() {
      const sel = window.getSelection ? String(window.getSelection()).trim() : '';
      if (!sel) {
        showToast('Highlight text inside the document first to attach a quote.');
        return;
      }
      pendingQuoteText = sel.slice(0, 220);
      const q = document.getElementById('comment-quote-preview');
      if (q) {
        q.innerText = 'â€œ' + pendingQuoteText + 'â€';
        q.style.display = 'block';
      }
    }

    async function loadComments() {
      const list = document.getElementById('comments-list');
      if (!list) return;
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/comments${AUTH_QS}`, { headers: BASE_HEADERS });
        if (!res.ok) { list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;">Comments unavailable.</div>'; return; }
        const data = await res.json();
        const items = data.comments || [];
        const openCount = items.filter(c => !c.is_resolved).length;
        const badge = document.getElementById('comments-badge');
        if (badge) {
          badge.innerText = String(openCount);
          badge.style.display = openCount > 0 ? 'inline-block' : 'none';
        }
        if (!items.length) {
          list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;text-align:center;padding:16px;">No comments yet. Start a discussion!</div>';
          return;
        }
        list.innerHTML = items.map(c => `
          <div class="drawer-card ${c.is_resolved ? 'resolved' : ''}">
            <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:4px;">
              <span style="font-weight:700;font-size:12px;">${escWS(c.author_name || 'User')}</span>
              <span style="font-size:10.5px;color:var(--text-secondary);">${c.created_at ? new Date(c.created_at).toLocaleString() : ''}</span>
            </div>
            ${c.quote_text ? `<div class="comment-quote">â€œ${escWS(c.quote_text)}â€</div>` : ''}
            <div style="font-size:12.5px;line-height:1.45;margin:4px 0 8px;">${escWS(c.comment_text)}</div>
            <div style="display:flex;justify-content:flex-end;">
              <button class="btn btn-sm" onclick="toggleResolveComment('${escWS(c.id)}', ${c.is_resolved ? 'false' : 'true'})">
                ${c.is_resolved ? 'â†© Reopen' : 'âœ“ Resolve'}
              </button>
            </div>
          </div>
        `).join('');
      } catch (_) {
        list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;">Could not load comments.</div>';
      }
    }

    async function submitComment() {
      const inp = document.getElementById('comment-input');
      if (!inp) return;
      const text = inp.value.trim();
      if (!text) return;
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/comments${AUTH_QS}`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', ...BASE_HEADERS },
          body: JSON.stringify({ comment_text: text, quote_text: pendingQuoteText })
        });
        if (res.ok) {
          inp.value = '';
          pendingQuoteText = '';
          const q = document.getElementById('comment-quote-preview');
          if (q) q.style.display = 'none';
          await loadComments();
          showToast('Comment posted');
        } else {
          const err = await res.json().catch(() => ({}));
          showToast(err.detail || 'Could not post comment');
        }
      } catch (_) { showToast('Network error posting comment'); }
    }

    async function toggleResolveComment(cid, resolveVal) {
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/comments/${encodeURIComponent(cid)}/resolve${AUTH_QS}`, {
          method: 'PATCH',
          headers: { 'Content-Type': 'application/json', ...BASE_HEADERS },
          body: JSON.stringify({ resolved: resolveVal })
        });
        if (res.ok) await loadComments();
      } catch (_) {}
    }

    async function loadVersions() {
      const list = document.getElementById('versions-list');
      if (!list) return;
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/versions${AUTH_QS}`, { headers: BASE_HEADERS });
        if (!res.ok) { list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;">Version history unavailable.</div>'; return; }
        const data = await res.json();
        const versions = data.versions || [];
        if (!versions.length) {
          list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;text-align:center;padding:16px;">Initial v1.0 active â€” save edits to create checkpoints.</div>';
          return;
        }
        list.innerHTML = versions.map(v => `
          <div class="drawer-card">
            <div style="display:flex;justify-content:space-between;align-items:center;">
              <span style="font-weight:800;">Version v${escWS(v.version_number)}.0</span>
              <span style="font-size:11px;color:var(--text-secondary);">${v.created_at ? new Date(v.created_at).toLocaleString() : ''}</span>
            </div>
            <div style="font-size:11.5px;color:var(--text-secondary);margin:4px 0;">By ${escWS(v.created_by_name || 'User')} â€¢ ${escWS(v.change_notes || 'Updated file')}</div>
            ${CAN_EDIT ? `<button class="btn btn-sm" style="margin-top:4px;" onclick="restoreVersion('${escWS(v.id)}', ${Number(v.version_number) || 1})">â†º Restore This Version</button>` : ''}
          </div>
        `).join('');
      } catch (_) {
        list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;">Could not load version history.</div>';
      }
    }

    async function restoreVersion(vid, vnum) {
      if (!CAN_EDIT) return;
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/versions/${encodeURIComponent(vid)}/restore${AUTH_QS}`, {
          method: 'POST', headers: BASE_HEADERS
        });
        if (res.ok) {
          showToast(`Restored to v${vnum}. Reloading...`);
          setTimeout(() => window.location.reload(), 650);
        } else {
          const d = await res.json().catch(() => ({}));
          showToast(d.detail || 'Restore failed');
        }
      } catch (_) { showToast('Restore failed'); }
    }

    async function loadDocInfo() {
      const card = document.getElementById('doc-info-card');
      if (!card) return;
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/info${AUTH_QS}`, { headers: BASE_HEADERS });
        const d = await res.json();
        const bytes = Number(d.file_size_bytes || 0);
        const sizeLabel = bytes >= 1048576 ? (bytes/1048576).toFixed(2)+' MB' : (bytes >= 1024 ? (bytes/1024).toFixed(1)+' KB' : bytes+' B');
        card.innerHTML = `
          <div class="info-row"><span class="info-label">Title</span><span class="info-val">${escWS(d.title || DOC_INFO.title)}</span></div>
          <div class="info-row"><span class="info-label">File Name</span><span class="info-val">${escWS(d.file_name || DOC_INFO.file_name)}</span></div>
          <div class="info-row"><span class="info-label">Type</span><span class="info-val">${escWS(d.file_type || DOC_INFO.file_type)}</span></div>
          <div class="info-row"><span class="info-label">Size</span><span class="info-val">${sizeLabel}</span></div>
          <div class="info-row"><span class="info-label">Version</span><span class="info-val">v${escWS(d.version_number || 1)}.0</span></div>
          <div class="info-row"><span class="info-label">Your Access</span><span class="info-val">${escWS(d.access_level || ACCESS_LEVEL)}</span></div>
          <div class="info-row"><span class="info-label">Owner</span><span class="info-val">${escWS(d.author_name || 'Organization Member')}</span></div>
          <div class="info-row"><span class="info-label">Updated</span><span class="info-val">${d.updated_at ? new Date(d.updated_at).toLocaleString() : 'Just now'}</span></div>
        `;
      } catch (_) {
        card.innerHTML = '<div style="color:var(--text-secondary);">Could not fetch file info.</div>';
      }
    }

    function openShareModal() {
      const m = document.getElementById('share-modal');
      const dl = document.getElementById('direct-link-input');
      if (dl) dl.value = window.location.href;
      if (m) m.classList.add('open');
      loadShares();
    }

    function closeShareModal() {
      const m = document.getElementById('share-modal');
      if (m) m.classList.remove('open');
    }

    async function loadShares() {
      const list = document.getElementById('shares-list');
      if (!list) return;
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/shares${AUTH_QS}`, { headers: BASE_HEADERS });
        if (!res.ok) { list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;">Active via organization permissions.</div>'; return; }
        const data = await res.json();
        const shares = data.shares || [];
        if (!shares.length) {
          list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;">No external or custom share links created yet.</div>';
          return;
        }
        list.innerHTML = shares.map(s => `
          <div class="drawer-card" style="display:flex;justify-content:space-between;align-items:center;gap:8px;">
            <div style="min-width:0;">
              <div style="font-weight:700;font-size:12px;overflow:hidden;text-overflow:ellipsis;">${escWS(s.shared_with_name || s.shared_with_email || (s.is_public ? 'Anyone with Link' : s.shared_with_role || 'Member'))}</div>
              <div style="font-size:11px;color:var(--text-secondary);">${escWS(s.permission_level || 'Viewer')}</div>
            </div>
            ${s.share_url ? `<button class="btn btn-sm" onclick="copyText('${escWS(s.share_url)}')">ðŸ“‹ Copy</button>` : ''}
          </div>
        `).join('');
      } catch (_) {
        list.innerHTML = '<div style="color:var(--text-secondary);font-size:12px;">Could not load shares.</div>';
      }
    }

    async function createNewShare() {
      const email = (document.getElementById('share-target-email')?.value || '').trim();
      const perm = document.getElementById('share-perm-select')?.value || 'Viewer';
      try {
        const res = await fetch(`/api/documents/${DOC_INFO.id}/collab/share${AUTH_QS}`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', ...BASE_HEADERS },
          body: JSON.stringify({ email: email || null, permission_level: perm, is_public: !email })
        });
        const data = await res.json();
        if (res.ok) {
          if (data.share_url) copyText(data.share_url);
          if (document.getElementById('share-target-email')) document.getElementById('share-target-email').value = '';
          await loadShares();
          showToast(data.share_url ? 'Share link created & copied!' : 'Shared successfully!');
        } else {
          showToast(data.detail || 'Could not create share');
        }
      } catch (_) { showToast('Network error creating share'); }
    }

    function copyText(txt) {
      navigator.clipboard.writeText(txt).then(() => showToast('Link copied to clipboard!'));
    }

    function copyCollabLink() {
      copyText(window.location.href);
    }

    setTimeout(() => { try { loadComments(); } catch (_) {} }, 500);
"""


# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
# 1. COLLABORATIVE WORD / DOCUMENT STUDIO (Google Docs / MS Word Style)
# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

def render_collaborative_document_html(
    doc: Dict[str, Any],
    initial_data: Dict[str, Any],
    current_user: Dict[str, Any],
    token: str,
    can_edit: bool = True,
    access_level: str = "editor"
) -> str:
    doc_id = str(doc.get("id"))
    doc_title = str(doc.get("title") or doc.get("file_name") or "Document")
    file_name = str(doc.get("file_name") or f"{doc_title}.docx")
    safe_title = _html.escape(doc_title)
    safe_file_name = _html.escape(file_name)
    file_type = (doc.get("file_type") or "DOCX").upper()
    version_num = f"v{doc.get('version_number') or 1}.0"
    content_html = initial_data.get("content") or "<p></p>"
    can_comment = can_edit or access_level in ("owner", "editor", "commenter")
    is_owner = access_level == "owner"

    role_badge = {
        "owner": "Owner",
        "editor": "Editor",
        "commenter": "Commenter",
    }.get(access_level, "Viewer")

    save_btn_html = (
        '<button class="btn btn-primary" onclick="saveDocument()">ðŸ’¾ Save &amp; Version</button>'
        if can_edit
        else f'<span class="badge-role">ðŸ‘ï¸ {role_badge} Mode</span>'
    )
    toolbar_style = "" if can_edit else 'style="display: none;"'
    editable_attr = 'contenteditable="true"' if can_edit else 'contenteditable="false"'
    status_text = f"All changes saved to {BRAND_NAME}" if can_edit else f"{role_badge} Mode â€¢ Read Access"
    footer_text = f"{BRAND_NAME} Unified Collaborative Word Suite â€¢ Live Autosave Active" if can_edit else f"{BRAND_NAME} Unified Collaborative Word Suite â€¢ Read Mode"

    user_json = json.dumps(current_user).replace("</script>", "<\\/script>")
    token_json = json.dumps(token or "").replace("</script>", "<\\/script>")
    doc_json = json.dumps({
        "id": doc_id,
        "institute_id": str(doc.get("institute_id") or ""),
        "title": doc_title,
        "file_name": file_name,
        "file_type": file_type,
        "version_number": version_num,
        "can_edit": can_edit,
        "access_level": access_level
    }).replace("</script>", "<\\/script>")

    doc_css = """
    .doc-outline {
      width: 225px; flex-shrink: 0; background: var(--bg-panel);
      border-right: 1px solid var(--border-color);
      display: flex; flex-direction: column; overflow-y: auto; padding: 12px 10px; gap: 4px;
    }
    .doc-outline.collapsed { display: none; }
    .outline-title {
      font-size: 11px; font-weight: 800; text-transform: uppercase; letter-spacing: 0.6px;
      color: var(--text-secondary); padding: 4px 8px 8px; border-bottom: 1px solid var(--border-color); margin-bottom: 4px;
    }
    .outline-item {
      padding: 6px 8px; border-radius: 6px; font-size: 12px; color: var(--text-primary);
      cursor: pointer; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .outline-item:hover { background: var(--primary-soft); color: var(--primary); }
    .outline-h2 { padding-left: 16px; font-size: 11.5px; color: var(--text-secondary); }
    .outline-h3 { padding-left: 24px; font-size: 11px; color: var(--text-secondary); }

    /* CRITICAL LAYOUT FIX: display:block prevents flex height clipping beyond 1056px */
    .document-viewport {
      flex: 1;
      display: block;
      overflow-y: auto;
      overflow-x: auto;
      padding: 28px 24px 72px;
      background: var(--bg-page);
    }
    .document-page {
      width: min(850px, 100%);
      min-height: 1056px;
      height: auto;
      margin: 0 auto;
      background: #FFFFFF !important;
      color: #1E293B !important;
      border-radius: 6px;
      box-shadow: 0 4px 24px rgba(15, 23, 42, 0.10), 0 1px 3px rgba(15, 23, 42, 0.06);
      padding: 60px 68px;
      outline: none;
      font-family: 'Plus Jakarta Sans', Calibri, Arial, sans-serif;
      font-size: 15px;
      line-height: 1.7;
      word-wrap: break-word;
      overflow-wrap: break-word;
      transform-origin: top center;
    }
    .document-page h1 { font-size: 26px; font-weight: 800; margin: 16px 0 8px; color: #0F172A; }
    .document-page h2 { font-size: 20px; font-weight: 700; margin: 14px 0 7px; color: #1E293B; }
    .document-page h3 { font-size: 17px; font-weight: 700; margin: 12px 0 6px; color: #334155; }
    .document-page p { margin-bottom: 10px; }
    .document-page ul, .document-page ol { margin: 6px 0 12px 26px; }
    .document-page li { margin-bottom: 4px; }
    .document-page blockquote {
      border-left: 4px solid #2563EB; padding: 6px 14px; margin: 10px 0;
      color: #475569; background: #F8FAFC; border-radius: 0 6px 6px 0;
    }
    .document-page pre, .document-page code {
      background: #F1F5F9; padding: 2px 6px; border-radius: 4px; font-family: var(--font-mono); font-size: 13px;
    }
    .document-page table, .document-page table.doc-table {
      width: 100%; border-collapse: collapse; margin: 12px 0 16px;
    }
    .document-page td, .document-page th {
      border: 1px solid #CBD5E1; padding: 8px 10px; text-align: left; vertical-align: top;
    }
    .document-page th { background: #F1F5F9; font-weight: 700; color: #0F172A; }
    .document-page img { max-width: 100%; height: auto; border-radius: 4px; margin: 8px 0; display: block; }
    .document-page .doc-hf-banner {
      background: #F8FAFC; border: 1px dashed #CBD5E1; border-radius: 6px;
      padding: 6px 12px; margin: 6px 0 14px; font-size: 12.5px; color: #475569;
    }
    .document-page .doc-textbox {
      border: 1px solid #93C5FD; background: #EFF6FF; border-radius: 8px;
      padding: 10px 14px; margin: 10px 0;
    }
    .document-page .doc-footnotes {
      margin-top: 28px; padding-top: 12px; border-top: 1px solid #CBD5E1;
      font-size: 12.5px; color: #475569;
    }
    .document-page hr { border: none; border-top: 1px solid #CBD5E1; margin: 18px 0; }
    @media (max-width: 900px) {
      .doc-outline { display: none; }
      .document-page { padding: 32px 24px; }
    }
    @media print {
      .editor-header, .toolbar, .doc-outline, .side-drawer, .status-bar, .find-bar { display: none !important; }
      .document-viewport { overflow: visible; padding: 0; background: #fff; }
      .document-page { box-shadow: none; width: 100%; padding: 0; margin: 0; transform: none !important; }
    }
    """

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>{safe_title} - {BRAND_NAME} Live Document Studio</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@400;500;600;700;800&family=JetBrains+Mono:wght@400;500&display=swap" rel="stylesheet">
  <style>
{_SHARED_WORKSPACE_CSS}
{doc_css}
  </style>
</head>
<body>

  <header class="editor-header">
    <div class="header-left">
      <div class="brand-icon" style="background:linear-gradient(135deg,#2563EB,#4F46E5);">W</div>
      <div class="doc-meta">
        <div class="doc-title-row">
          <span class="doc-title" id="doc-title" title="{safe_file_name}">{safe_title}</span>
          <span class="badge-type" style="background:#2563EB;color:#fff;">{_html.escape(file_type)}</span>
          <span class="badge-ver" id="version-badge">{_html.escape(version_num)}</span>
        </div>
        <div class="save-status">
          <span class="status-dot" id="status-dot"></span>
          <span id="status-text">{status_text}</span>
        </div>
      </div>
    </div>

    <div class="header-right">
      <div class="online-pill">
        <span class="status-dot" style="width:6px;height:6px;"></span>
        <span id="online-count">1</span> Live
      </div>
      <div class="collab-group" id="collab-avatars"></div>
      <button class="btn" onclick="toggleOutline()" title="Document Outline">ðŸ“‘ Outline</button>
      <button class="btn" onclick="toggleFindBar()" title="Find &amp; Replace (Ctrl+F)">ðŸ”Ž</button>
      {_shared_header_actions_buttons(can_edit)}
      <button class="btn" onclick="window.print()" title="Print / Save PDF">ðŸ–¨ï¸ Print</button>
      <button class="btn" onclick="exportDocx()">ðŸ“¥ Export</button>
      {save_btn_html}
    </div>
  </header>

  <div class="toolbar" id="toolbar" {toolbar_style}>
    <button class="tool-btn" onclick="execCmd('undo')" title="Undo (Ctrl+Z)">â†¶</button>
    <button class="tool-btn" onclick="execCmd('redo')" title="Redo (Ctrl+Y)">â†·</button>
    <div class="tool-divider"></div>
    <select class="tool-select" id="heading-select" onchange="applyHeading(this.value)">
      <option value="P">Normal Text</option>
      <option value="H1">Heading 1</option>
      <option value="H2">Heading 2</option>
      <option value="H3">Heading 3</option>
      <option value="BLOCKQUOTE">Quote</option>
    </select>
    <select class="tool-select" onchange="execCmd('fontName', this.value)" title="Font Family">
      <option value="Plus Jakarta Sans">Sans (Modern)</option>
      <option value="Calibri">Calibri</option>
      <option value="Georgia">Georgia (Serif)</option>
      <option value="Times New Roman">Times New Roman</option>
      <option value="JetBrains Mono">Monospace</option>
    </select>
    <select class="tool-select" onchange="applyFontSizePx(this.value)" title="Font Size">
      <option value="">Size</option>
      <option value="12px">12</option>
      <option value="14px">14</option>
      <option value="15px" selected>15</option>
      <option value="18px">18</option>
      <option value="22px">22</option>
      <option value="28px">28</option>
    </select>
    <div class="tool-divider"></div>
    <button class="tool-btn" onclick="execCmd('bold')" title="Bold (Ctrl+B)"><b>B</b></button>
    <button class="tool-btn" onclick="execCmd('italic')" title="Italic (Ctrl+I)"><i>I</i></button>
    <button class="tool-btn" onclick="execCmd('underline')" title="Underline (Ctrl+U)"><u>U</u></button>
    <button class="tool-btn" onclick="execCmd('strikeThrough')" title="Strikethrough"><s>S</s></button>
    <input type="color" class="tool-color" value="#1E293B" title="Text Color" onchange="execCmd('foreColor', this.value)" />
    <input type="color" class="tool-color" value="#FEF08A" title="Highlight Color" onchange="execCmd('hiliteColor', this.value)" />
    <div class="tool-divider"></div>
    <button class="tool-btn" onclick="execCmd('justifyLeft')" title="Align Left">â—§</button>
    <button class="tool-btn" onclick="execCmd('justifyCenter')" title="Align Center">â—«</button>
    <button class="tool-btn" onclick="execCmd('justifyRight')" title="Align Right">â—¨</button>
    <button class="tool-btn" onclick="execCmd('justifyFull')" title="Justify">â–¤</button>
    <div class="tool-divider"></div>
    <button class="tool-btn" onclick="execCmd('insertUnorderedList')" title="Bullets">â€¢â‰¡</button>
    <button class="tool-btn" onclick="execCmd('insertOrderedList')" title="Numbered">1.â‰¡</button>
    <button class="tool-btn" onclick="execCmd('outdent')" title="Outdent">â‡¤</button>
    <button class="tool-btn" onclick="execCmd('indent')" title="Indent">â‡¥</button>
    <div class="tool-divider"></div>
    <button class="tool-btn" onclick="insertTable()" title="Insert Table">â–¦ Table</button>
    <button class="tool-btn" onclick="insertLink()" title="Insert Link">ðŸ”—</button>
    <button class="tool-btn" onclick="document.getElementById('doc-img-upload').click()" title="Insert Image">ðŸ–¼ï¸ Image</button>
    <input type="file" id="doc-img-upload" accept="image/*" style="display:none;" onchange="insertUploadedImage(this)" />
    <button class="tool-btn" onclick="execCmd('insertHorizontalRule')" title="Divider Line">â€•</button>
    <button class="tool-btn" onclick="execCmd('removeFormat')" title="Clear Formatting">Tx</button>
    <div style="margin-left:auto;display:flex;align-items:center;gap:8px;font-size:11.5px;color:var(--text-secondary);">
      <select class="tool-select" id="doc-zoom" onchange="setDocZoom(this.value)" title="Page Zoom">
        <option value="0.8">80%</option>
        <option value="0.9">90%</option>
        <option value="1" selected>100%</option>
        <option value="1.15">115%</option>
        <option value="1.25">125%</option>
      </select>
      <span id="stat-words">Words: 0</span>
    </div>
  </div>

  <!-- Floating Find & Replace -->
  <div class="find-bar" id="find-bar">
    <div style="display:flex;justify-content:space-between;align-items:center;font-size:12px;font-weight:700;">
      <span>ðŸ”Ž Find &amp; Replace</span>
      <button class="btn btn-sm" onclick="toggleFindBar(false)">âœ•</button>
    </div>
    <input id="find-input" class="drawer-input" type="text" placeholder="Find text..." onkeydown="if(event.key==='Enter') findNextInDoc()" />
    <input id="replace-input" class="drawer-input" type="text" placeholder="Replace with..." />
    <div style="display:flex;gap:6px;justify-content:flex-end;">
      <button class="btn btn-sm" onclick="findNextInDoc()">Find Next</button>
      {('<button class="btn btn-primary btn-sm" onclick="replaceAllInDoc()">Replace All</button>' if can_edit else '')}
    </div>
  </div>

  <div class="workspace-shell">
    <aside class="doc-outline" id="doc-outline">
      <div class="outline-title">Document Outline</div>
      <div id="outline-list" style="display:flex;flex-direction:column;gap:2px;"></div>
    </aside>

    <main class="workspace-main">
      <div class="document-viewport">
        <div class="document-page" id="doc-editor" {editable_attr} spellcheck="true">{content_html}</div>
      </div>
    </main>

    {_shared_drawers_and_modal_html(safe_title, can_comment=can_comment, can_edit=can_edit, is_owner=is_owner)}
  </div>

  <footer class="status-bar">
    <span>{footer_text}</span>
    <span id="footer-save-time">Last saved: Just now</span>
  </footer>

  <script>
    const CAN_EDIT = {"true" if can_edit else "false"};
    const ACCESS_LEVEL = {json.dumps(access_level)};
    const CURRENT_USER = {user_json};
    const DOC_INFO = {doc_json};
    const AUTH_TOKEN = {token_json};
    const AUTH_QS = AUTH_TOKEN ? `?token=${{encodeURIComponent(AUTH_TOKEN)}}` : '';
    const BASE_HEADERS = {{
      ...(AUTH_TOKEN ? {{ 'Authorization': `Bearer ${{AUTH_TOKEN}}` }} : {{}}),
      ...(DOC_INFO.institute_id ? {{ 'X-Institute-Id': DOC_INFO.institute_id }} : {{}})
    }};

    const editor = document.getElementById('doc-editor');
    let autoSaveTimer = null;
    let isDirty = false;
    let ws = null;

{_shared_workspace_js(can_edit=can_edit, access_level=access_level)}

    function toggleOutline() {{
      const o = document.getElementById('doc-outline');
      if (o) o.classList.toggle('collapsed');
    }}

    function rebuildOutline() {{
      const list = document.getElementById('outline-list');
      if (!list) return;
      const nodes = editor.querySelectorAll('h1, h2, h3, .doc-hf-banner');
      if (!nodes.length) {{
        list.innerHTML = '<div style="font-size:11.5px;color:var(--text-secondary);padding:8px;">Headings (H1â€“H3) will appear here as you structure your document.</div>';
        return;
      }}
      list.innerHTML = '';
      nodes.forEach((el, idx) => {{
        const tag = el.tagName;
        const item = document.createElement('div');
        item.className = 'outline-item ' + (tag === 'H2' ? 'outline-h2' : (tag === 'H3' ? 'outline-h3' : ''));
        item.innerText = (el.innerText || ('Section ' + (idx + 1))).trim().slice(0, 48);
        item.onclick = () => el.scrollIntoView({{ behavior: 'smooth', block: 'center' }});
        list.appendChild(item);
      }});
    }}

    function setDocZoom(z) {{
      editor.style.transform = `scale(${{z}})`;
    }}

    function execCmd(cmd, val = null) {{
      if (!CAN_EDIT) return;
      editor.focus();
      document.execCommand(cmd, false, val);
      triggerDirty();
    }}

    function applyHeading(tag) {{
      if (!CAN_EDIT) return;
      document.execCommand('formatBlock', false, tag);
      editor.focus();
      triggerDirty();
    }}

    function applyFontSizePx(px) {{
      if (!CAN_EDIT || !px) return;
      const sel = window.getSelection();
      if (!sel || !sel.rangeCount || sel.isCollapsed) return;
      const span = document.createElement('span');
      span.style.fontSize = px;
      try {{
        sel.getRangeAt(0).surroundContents(span);
        triggerDirty();
      }} catch (_) {{
        execCmd('fontSize', '4');
      }}
    }}

    function insertTable() {{
      if (!CAN_EDIT) return;
      const tbl = '<table class="doc-table"><tr><th>Header 1</th><th>Header 2</th><th>Header 3</th></tr><tr><td>Data 1</td><td>Data 2</td><td>Data 3</td></tr><tr><td>Data 4</td><td>Data 5</td><td>Data 6</td></tr></table><p></p>';
      document.execCommand('insertHTML', false, tbl);
      triggerDirty();
    }}

    function insertLink() {{
      if (!CAN_EDIT) return;
      const url = prompt('Enter URL (https://...):', 'https://');
      if (url && /^https?:\\/\\//i.test(url.trim())) {{
        execCmd('createLink', url.trim());
      }}
    }}

    function insertUploadedImage(input) {{
      if (!CAN_EDIT || !input.files || !input.files[0]) return;
      const file = input.files[0];
      const reader = new FileReader();
      reader.onload = (ev) => {{
        const dataUrl = ev.target && ev.target.result;
        if (dataUrl) {{
          editor.focus();
          document.execCommand('insertHTML', false, `<p><img src="${{dataUrl}}" alt="Embedded image" /></p>`);
          triggerDirty();
        }}
      }};
      reader.readAsDataURL(file);
      input.value = '';
    }}

    function toggleFindBar(forceState) {{
      const bar = document.getElementById('find-bar');
      if (!bar) return;
      const open = forceState !== undefined ? forceState : !bar.classList.contains('open');
      bar.classList.toggle('open', open);
      if (open) document.getElementById('find-input')?.focus();
    }}

    function findNextInDoc() {{
      const q = document.getElementById('find-input')?.value;
      if (!q) return;
      if (window.find) window.find(q, false, false, true);
    }}

    function replaceAllInDoc() {{
      if (!CAN_EDIT) return;
      const q = document.getElementById('find-input')?.value || '';
      const r = document.getElementById('replace-input')?.value || '';
      if (!q) return;
      const walker = document.createTreeWalker(editor, NodeFilter.SHOW_TEXT);
      let count = 0;
      const nodes = [];
      let n;
      while ((n = walker.nextNode())) nodes.push(n);
      nodes.forEach(node => {{
        if (node.nodeValue && node.nodeValue.includes(q)) {{
          const parts = node.nodeValue.split(q);
          count += parts.length - 1;
          node.nodeValue = parts.join(r);
        }}
      }});
      if (count > 0) triggerDirty();
      showToast(count ? `Replaced ${{count}} occurrence(s)` : 'No matches found');
    }}

    window.addEventListener('keydown', (e) => {{
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'f') {{
        e.preventDefault();
        toggleFindBar(true);
      }} else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's' && CAN_EDIT) {{
        e.preventDefault();
        saveDocument();
      }}
    }});

    function updateWordCount() {{
      const text = editor.innerText || '';
      const words = text.trim() ? text.trim().split(/\\s+/).length : 0;
      const chars = text.length;
      const el = document.getElementById('stat-words');
      if (el) el.innerText = `Words: ${{words}} â€¢ Chars: ${{chars}}`;
    }}

    function triggerDirty() {{
      if (!CAN_EDIT) return;
      isDirty = true;
      document.getElementById('status-dot').className = 'status-dot dirty';
      document.getElementById('status-text').innerText = 'Unsaved changes...';
      updateWordCount();
      rebuildOutline();
      if (autoSaveTimer) clearTimeout(autoSaveTimer);
      autoSaveTimer = setTimeout(saveDocument, 4000);
      broadcastEdit();
    }}

    if (CAN_EDIT) {{
      editor.addEventListener('input', triggerDirty);
    }} else {{
      editor.setAttribute('contenteditable', 'false');
    }}
    updateWordCount();
    rebuildOutline();

    async function saveDocument() {{
      if (!CAN_EDIT) return;
      if (autoSaveTimer) clearTimeout(autoSaveTimer);
      document.getElementById('status-text').innerText = 'Saving version...';
      try {{
        const res = await fetch(`/api/documents/${{DOC_INFO.id}}/collab/save${{AUTH_QS}}`, {{
          method: 'POST',
          headers: {{ 'Content-Type': 'application/json', ...BASE_HEADERS }},
          body: JSON.stringify({{ content: editor.innerHTML }})
        }});
        const data = await res.json();
        if (res.ok && data.success) {{
          isDirty = false;
          document.getElementById('status-dot').className = 'status-dot';
          document.getElementById('status-text').innerText = `Saved ${{data.version_number || ''}}`;
          if (data.version_number) document.getElementById('version-badge').innerText = data.version_number;
          document.getElementById('footer-save-time').innerText = `Last saved: ${{new Date().toLocaleTimeString()}}`;
          showToast(`Saved version ${{data.version_number || ''}} successfully`);
        }} else {{
          document.getElementById('status-text').innerText = data.detail || 'Save error';
        }}
      }} catch (e) {{
        document.getElementById('status-text').innerText = 'Save error';
      }}
    }}

    function exportDocx() {{
      window.location.href = `/api/documents/${{DOC_INFO.id}}/download${{AUTH_QS}}`;
    }}

    function getCaretOffset(element) {{
      let caretOffset = 0;
      const sel = window.getSelection();
      if (sel && sel.rangeCount > 0) {{
        const range = sel.getRangeAt(0);
        const preCaretRange = range.cloneRange();
        preCaretRange.selectNodeContents(element);
        preCaretRange.setEnd(range.endContainer, range.endOffset);
        caretOffset = preCaretRange.toString().length;
      }}
      return caretOffset;
    }}

    function setCaretOffset(element, offset) {{
      const range = document.createRange();
      const sel = window.getSelection();
      let currentOffset = 0;
      let found = false;
      function walk(node) {{
        if (found) return;
        if (node.nodeType === Node.TEXT_NODE) {{
          const nextOffset = currentOffset + node.length;
          if (offset >= currentOffset && offset <= nextOffset) {{
            range.setStart(node, offset - currentOffset);
            range.collapse(true);
            found = true;
            return;
          }}
          currentOffset = nextOffset;
        }} else {{
          for (let i = 0; i < node.childNodes.length; i++) {{
            walk(node.childNodes[i]);
            if (found) return;
          }}
        }}
      }}
      walk(element);
      if (!found) {{
        range.selectNodeContents(element);
        range.collapse(false);
      }}
      sel.removeAllRanges();
      sel.addRange(range);
    }}

    let broadcastDebounceTimer = null;
    function broadcastEdit() {{
      if (!CAN_EDIT) return;
      if (broadcastDebounceTimer) clearTimeout(broadcastDebounceTimer);
      broadcastDebounceTimer = setTimeout(() => {{
        if (ws && ws.readyState === WebSocket.OPEN) {{
          ws.send(JSON.stringify({{
            type: 'content_edit',
            content: editor.innerHTML,
            cursor_pos: getCaretOffset(editor)
          }}));
        }}
      }}, 40);
    }}

    let MY_CONN_ID = null;
    let lastKnownVersion = 0;

    function initWebSocket() {{
      const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const wsUrl = `${{proto}}//${{window.location.host}}/api/ws/documents/${{DOC_INFO.id}}?token=${{AUTH_TOKEN}}&client_id=${{encodeURIComponent(CURRENT_USER.id)}}&name=${{encodeURIComponent(CURRENT_USER.name || CURRENT_USER.full_name || 'Collaborator')}}`;
      try {{
        ws = new WebSocket(wsUrl);
        ws.onopen = () => ws.send(JSON.stringify({{ type: 'join', user: CURRENT_USER }}));
        ws.onmessage = (event) => {{
          try {{
            const msg = JSON.parse(event.data);
            if (msg.type === 'init') {{
              MY_CONN_ID = msg.my_user ? msg.my_user.conn_id : null;
              updateUsers(msg.users || []);
              if (msg.version) lastKnownVersion = msg.version;
            }} else if (msg.type === 'user_joined' || msg.type === 'user_left') {{
              updateUsers(msg.users || []);
            }} else if (msg.type === 'content_updated') {{
              if (msg.conn_id !== MY_CONN_ID && msg.author_id !== CURRENT_USER.id && editor.innerHTML !== msg.content) {{
                const isFocused = (document.activeElement === editor);
                if (isFocused) {{
                  const savedOffset = getCaretOffset(editor);
                  editor.innerHTML = msg.content;
                  setCaretOffset(editor, savedOffset);
                }} else {{
                  editor.innerHTML = msg.content;
                }}
                updateWordCount();
                rebuildOutline();
                document.getElementById('status-dot').className = 'status-dot';
                document.getElementById('status-text').innerText = `Live synced with ${{msg.author_name || 'Collaborator'}}`;
              }}
            }} else if (msg.type === 'saved' && msg.version) {{
              document.getElementById('version-badge').innerText = `v${{msg.version}}.0`;
              document.getElementById('status-text').innerText = `Saved v${{msg.version}}.0`;
              document.getElementById('status-dot').className = 'status-dot';
            }} else if (msg.type === 'version_restored') {{
              clearTimeout(autoSaveTimer);
              isDirty = false;
              showToast(`Document restored to v${{msg.version_number || ''}}. Reloading...`);
              setTimeout(() => window.location.reload(), 450);
            }}
          }} catch (_) {{}}
        }};
        ws.onclose = () => setTimeout(initWebSocket, 2000);
      }} catch (_) {{
        setTimeout(initWebSocket, 2000);
      }}
    }}

    async function pollCollabFallback() {{
      if (document.visibilityState === 'hidden') return;
      if (ws && ws.readyState === WebSocket.OPEN) return;
      try {{
        const sep = AUTH_QS ? '&' : '?';
        const res = await fetch(`/api/documents/${{DOC_INFO.id}}/collab/poll${{AUTH_QS}}${{sep}}since_version=${{lastKnownVersion}}`, {{
          headers: BASE_HEADERS
        }});
        if (res.ok) {{
          const pollData = await res.json();
          if (pollData.users) updateUsers(pollData.users);
          if (pollData.events && pollData.events.length) {{
            pollData.events.forEach(ev => {{
              if (ev.type === 'content_updated' && ev.author_id !== CURRENT_USER.id && editor.innerHTML !== ev.content) {{
                const isFocused = (document.activeElement === editor);
                if (isFocused) {{
                  const off = getCaretOffset(editor);
                  editor.innerHTML = ev.content;
                  setCaretOffset(editor, off);
                }} else {{
                  editor.innerHTML = ev.content;
                }}
                updateWordCount();
                rebuildOutline();
              }}
            }});
            lastKnownVersion = pollData.version || lastKnownVersion;
          }}
        }}
      }} catch (_) {{}}
    }}
    setInterval(pollCollabFallback, 8000);

    function updateUsers(users) {{
      const avatars = document.getElementById('collab-avatars');
      if (!avatars) return;
      avatars.innerHTML = '';
      (users || []).slice(0, 5).forEach(u => {{
        const d = document.createElement('div');
        d.className = 'collab-avatar';
        d.style.backgroundColor = u.color || '#2563EB';
        d.title = `${{u.name}} (${{u.role}})`;
        d.innerText = (u.name || 'U').charAt(0).toUpperCase();
        avatars.appendChild(d);
      }});
      const oc = document.getElementById('online-count');
      if (oc) oc.innerText = Math.max(1, (users || []).length);
    }}

    initWebSocket();
  </script>
</body>
</html>"""


# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
# 2. COLLABORATIVE PRESENTATION / SLIDE DECK STUDIO (PowerPoint / Slides)
# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

def render_collaborative_presentation_html(
    doc: Dict[str, Any],
    initial_data: Dict[str, Any],
    current_user: Dict[str, Any],
    token: str,
    can_edit: bool = True,
    access_level: str = "editor"
) -> str:
    doc_id = str(doc.get("id"))
    doc_title = str(doc.get("title") or doc.get("file_name") or "Presentation")
    file_name = str(doc.get("file_name") or f"{doc_title}.pptx")
    safe_title = _html.escape(doc_title)
    safe_file_name = _html.escape(file_name)
    file_type = (doc.get("file_type") or "PPTX").upper()
    version_num = f"v{doc.get('version_number') or 1}.0"
    slides = initial_data.get("slides") or []
    can_comment = can_edit or access_level in ("owner", "editor", "commenter")
    is_owner = access_level == "owner"

    save_btn_html = (
        '<button class="btn btn-primary" onclick="savePresentation()">ðŸ’¾ Save Deck</button>'
        if can_edit
        else f'<span class="badge-role">ðŸ‘ï¸ {"Commenter" if access_level == "commenter" else "Viewer"}</span>'
    )
    editable_attr = 'contenteditable="true"' if can_edit else 'contenteditable="false"'
    notes_readonly = '' if can_edit else 'readonly'
    status_text = f"All changes saved to {BRAND_NAME}" if can_edit else "View Only Mode â€¢ Read Access"

    initial_slides_json = json.dumps(slides).replace("</script>", "<\\/script>")
    user_json = json.dumps(current_user).replace("</script>", "<\\/script>")
    token_json = json.dumps(token or "").replace("</script>", "<\\/script>")
    doc_json = json.dumps({
        "id": doc_id,
        "institute_id": str(doc.get("institute_id") or ""),
        "title": doc_title,
        "file_name": file_name,
        "file_type": file_type,
        "version_number": version_num,
        "can_edit": can_edit,
        "access_level": access_level
    }).replace("</script>", "<\\/script>")

    deck_css = """
    .slide-sidebar {
      width: 245px; flex-shrink: 0; background: var(--bg-panel);
      border-right: 1px solid var(--border-color);
      padding: 12px; overflow-y: auto; display: flex; flex-direction: column; gap: 10px;
    }
    .thumb-card {
      background: var(--bg-subtle); border: 2px solid var(--border-color);
      border-radius: 10px; padding: 10px; cursor: pointer;
      transition: all 0.15s; position: relative; min-height: 82px;
    }
    .thumb-card:hover { border-color: var(--primary); }
    .thumb-card.active {
      border-color: var(--amber); background: rgba(245, 158, 11, 0.08);
    }
    .thumb-num { position: absolute; top: 7px; right: 9px; font-size: 10px; font-weight: 800; color: var(--text-secondary); }
    .thumb-title { font-size: 12px; font-weight: 700; margin-bottom: 3px; padding-right: 22px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .thumb-bullets { font-size: 10.5px; color: var(--text-secondary); display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }

    .canvas-stage {
      flex: 1; background: var(--bg-page); overflow: auto;
      padding: 20px 28px 40px; display: flex; flex-direction: column; align-items: center; gap: 14px;
    }
    .stage-nav { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
    .slide-canvas {
      width: min(940px, 100%); min-height: 520px; height: auto;
      border: 1px solid var(--border-color); border-radius: 14px;
      padding: 40px 52px; box-shadow: var(--shadow-lg);
      display: flex; flex-direction: column; gap: 18px; position: relative;
      transform-origin: top center; transition: transform 0.15s ease;
    }
    .slide-canvas.theme-slate { background: linear-gradient(135deg, #1E293B 0%, #0F172A 100%); color: #F8FAFC; }
    .slide-canvas.theme-indigo { background: linear-gradient(135deg, #312E81 0%, #1E1B4B 100%); color: #F8FAFC; }
    .slide-canvas.theme-emerald { background: linear-gradient(135deg, #064E3B 0%, #022C22 100%); color: #F8FAFC; }
    .slide-canvas.theme-white { background: #FFFFFF; color: #0F172A; }

    .canvas-title { font-size: 32px; font-weight: 800; line-height: 1.2; outline: none; border-bottom: 1px dashed transparent; }
    .canvas-title:focus { border-color: var(--amber); }
    .canvas-subtitle { font-size: 17px; font-weight: 600; color: #F59E0B; outline: none; border-bottom: 1px dashed transparent; margin-top: 6px; }
    .slide-canvas.theme-white .canvas-subtitle { color: #2563EB; }
    .canvas-subtitle:focus { border-color: var(--amber); }

    .canvas-bullets { display: flex; flex-direction: column; gap: 10px; }
    .bullet-row { display: flex; align-items: flex-start; gap: 10px; font-size: 15.5px; }
    .bullet-dot { width: 8px; height: 8px; border-radius: 50%; background: #F59E0B; margin-top: 7px; flex-shrink: 0; }
    .bullet-text { flex: 1; outline: none; border-bottom: 1px dashed transparent; }
    .bullet-text:focus { border-color: #F59E0B; }

    .slide-media-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 12px; }
    .slide-img-wrap { position: relative; background: rgba(0,0,0,0.22); border-radius: 10px; overflow: hidden; border: 1px solid rgba(255,255,255,0.14); }
    .slide-img-wrap img { width: 100%; max-height: 260px; object-fit: contain; display: block; }
    .slide-img-del { position: absolute; top: 6px; right: 6px; background: rgba(15,23,42,0.8); color: #fff; border: none; border-radius: 6px; padding: 3px 7px; font-size: 11px; cursor: pointer; }

    .slide-table-wrap table { width: 100%; border-collapse: collapse; margin-top: 4px; background: rgba(255,255,255,0.06); border-radius: 8px; overflow: hidden; }
    .slide-canvas.theme-white .slide-table-wrap table { background: #F8FAFC; }
    .slide-table-wrap td, .slide-table-wrap th { border: 1px solid rgba(148,163,184,0.35); padding: 7px 10px; font-size: 13px; text-align: left; }

    .notes-drawer {
      background: var(--bg-panel); border-top: 1px solid var(--border-color);
      padding: 7px 18px; font-size: 12px; display: flex; align-items: center; gap: 10px; flex-shrink: 0;
    }
    .notes-input {
      flex: 1; background: var(--bg-subtle); border: 1px solid var(--border-color);
      color: var(--text-primary); padding: 6px 10px; border-radius: 7px; font-size: 12px; outline: none;
    }

    .fullscreen-modal {
      display: none; position: fixed; inset: 0; width: 100vw; height: 100vh;
      background: #020617; z-index: 9999; flex-direction: column; align-items: center; justify-content: center; padding: 24px;
    }
    .fullscreen-modal.active { display: flex; }
    .fullscreen-slide {
      width: min(1200px, 94vw); max-height: 82vh; overflow-y: auto;
      background: linear-gradient(135deg, #1E293B 0%, #0F172A 100%); color: #F8FAFC;
      border-radius: 16px; padding: 48px 64px; display: flex; flex-direction: column; gap: 22px;
      box-shadow: 0 0 60px rgba(0,0,0,0.85);
    }
    .fs-pill {
      position: fixed; bottom: 18px; background: rgba(15, 23, 42, 0.9); border: 1px solid #334155;
      padding: 6px 16px; border-radius: 20px; font-size: 12px; color: #CBD5E1; display: flex; align-items: center; gap: 10px;
    }
    """

    edit_slide_tools = """
      <div class="toolbar">
        <button class="tool-btn" onclick="addSlide()">âž• New Slide</button>
        <button class="tool-btn" onclick="duplicateSlide()">â§‰ Duplicate</button>
        <button class="tool-btn" onclick="moveSlide(-1)">â†‘ Move Up</button>
        <button class="tool-btn" onclick="moveSlide(1)">â†“ Move Down</button>
        <button class="tool-btn" onclick="deleteCurrentSlide()">ðŸ—‘ï¸ Delete Slide</button>
        <div class="tool-divider"></div>
        <button class="tool-btn" onclick="addBullet()">â€¢+ Add Bullet</button>
        <button class="tool-btn" onclick="document.getElementById('slide-img-upload').click()">ðŸ–¼ï¸ Add Image</button>
        <input type="file" id="slide-img-upload" accept="image/*" style="display:none;" onchange="addSlideImage(this)" />
        <button class="tool-btn" onclick="addSlideTable()">â–¦ Add Table</button>
        <div class="tool-divider"></div>
        <select class="tool-select" id="slide-theme" onchange="setSlideTheme(this.value)">
          <option value="theme-slate">Theme: Midnight Slate</option>
          <option value="theme-indigo">Theme: Royal Indigo</option>
          <option value="theme-emerald">Theme: Emerald Executive</option>
          <option value="theme-white">Theme: Clean White</option>
        </select>
        <select class="tool-select" onchange="setSlideZoom(this.value)" title="Canvas Zoom">
          <option value="0.75">75%</option>
          <option value="0.9">90%</option>
          <option value="1" selected>100%</option>
          <option value="1.15">115%</option>
        </select>
      </div>
    """ if can_edit else ""

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>{safe_title} - {BRAND_NAME} Presentation Studio</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@400;500;600;700;800&family=JetBrains+Mono:wght@400;500&display=swap" rel="stylesheet">
  <style>
{_SHARED_WORKSPACE_CSS}
{deck_css}
  </style>
</head>
<body>

  <header class="editor-header">
    <div class="header-left">
      <div class="brand-icon" style="background:linear-gradient(135deg,#F59E0B,#EA580C);">P</div>
      <div class="doc-meta">
        <div class="doc-title-row">
          <span class="doc-title" id="doc-title" title="{safe_file_name}">{safe_title}</span>
          <span class="badge-type" style="background:#EA580C;color:#fff;">{_html.escape(file_type)}</span>
          <span class="badge-ver" id="version-badge">{_html.escape(version_num)}</span>
        </div>
        <div class="save-status">
          <span class="status-dot" id="status-dot"></span>
          <span id="status-text">{status_text}</span>
        </div>
      </div>
    </div>

    <div class="header-right">
      <div class="online-pill"><span class="status-dot" style="width:6px;height:6px;"></span><span id="online-count">1</span> Live</div>
      <div class="collab-group" id="collab-avatars"></div>
      <button class="btn" style="background:linear-gradient(135deg,#F59E0B,#D97706);color:#fff;border:none;" onclick="startSlideshow()">ðŸ“½ï¸ Present (F5)</button>
      {_shared_header_actions_buttons(can_edit)}
      <button class="btn" onclick="exportPPTX()">ðŸ“¥ Export (.pptx)</button>
      {save_btn_html}
    </div>
  </header>

  {edit_slide_tools}

  <div class="workspace-shell">
    <div class="slide-sidebar" id="slide-sidebar"></div>

    <main class="workspace-main">
      <div class="canvas-stage">
        <div class="stage-nav">
          <button class="btn btn-sm" onclick="prevSlide()">â—€ Prev</button>
          <span style="font-weight:700;font-size:12.5px;" id="slide-indicator">Slide 1 of 1</span>
          <button class="btn btn-sm" onclick="nextSlide()">Next â–¶</button>
        </div>

        <div class="slide-canvas theme-slate" id="slide-canvas">
          <div>
            <div class="canvas-title" id="canvas-title" {editable_attr} spellcheck="false" oninput="onSlideTitleChange(this.innerText)"></div>
            <div class="canvas-subtitle" id="canvas-subtitle" {editable_attr} spellcheck="false" oninput="onSlideSubtitleChange(this.innerText)"></div>
          </div>
          <div class="canvas-bullets" id="canvas-bullets"></div>
          <div class="slide-media-grid" id="canvas-images"></div>
          <div class="slide-table-wrap" id="canvas-tables"></div>
        </div>
      </div>

      <div class="notes-drawer">
        <span style="font-weight:700;color:var(--primary);">ðŸ“ Speaker Notes:</span>
        <input type="text" class="notes-input" id="notes-input" {notes_readonly} placeholder="Type private speaker notes..." oninput="onSlideNotesChange(this.value)" />
      </div>
    </main>

    {_shared_drawers_and_modal_html(safe_title, can_comment=can_comment, can_edit=can_edit, is_owner=is_owner)}
  </div>

  <div class="fullscreen-modal" id="fs-modal">
    <div class="fullscreen-slide" id="fs-slide">
      <div>
        <h1 id="fs-title" style="font-size:40px;font-weight:800;color:#fff;margin-bottom:10px;"></h1>
        <h3 id="fs-subtitle" style="font-size:20px;color:#F59E0B;"></h3>
      </div>
      <div id="fs-bullets" style="display:flex;flex-direction:column;gap:14px;font-size:20px;color:#F1F5F9;"></div>
      <div id="fs-images" class="slide-media-grid"></div>
      <div id="fs-tables" class="slide-table-wrap"></div>
      <div id="fs-notes-box" style="display:none;margin-top:auto;padding:12px 16px;background:rgba(0,0,0,0.35);border-radius:8px;font-size:14px;color:#CBD5E1;"></div>
    </div>
    <div class="fs-pill">
      <button class="btn btn-sm" style="background:#1E293B;color:#fff;" onclick="prevSlide();renderFullscreenSlide();">â—€</button>
      <span id="fs-counter">Slide 1 / 1</span>
      <button class="btn btn-sm" style="background:#1E293B;color:#fff;" onclick="nextSlide();renderFullscreenSlide();">â–¶</button>
      <span>â€¢</span>
      <button class="btn btn-sm" style="background:#1E293B;color:#fff;" onclick="toggleFsNotes()">ðŸ“ Notes (N)</button>
      <button class="btn btn-sm" style="background:#EF4444;color:#fff;border:none;" onclick="closeSlideshow()">ESC Exit</button>
    </div>
  </div>

  <script>
    const CAN_EDIT = {"true" if can_edit else "false"};
    const ACCESS_LEVEL = {json.dumps(access_level)};
    let slides = {initial_slides_json};
    const CURRENT_USER = {user_json};
    const DOC_INFO = {doc_json};
    const AUTH_TOKEN = {token_json};
    const AUTH_QS = AUTH_TOKEN ? `?token=${{encodeURIComponent(AUTH_TOKEN)}}` : '';
    const BASE_HEADERS = {{
      ...(AUTH_TOKEN ? {{ 'Authorization': `Bearer ${{AUTH_TOKEN}}` }} : {{}}),
      ...(DOC_INFO.institute_id ? {{ 'X-Institute-Id': DOC_INFO.institute_id }} : {{}})
    }};
    let activeSlideIdx = 0;
    let isDirty = false;
    let autoSaveTimer = null;
    let ws = null;
    let slideTheme = 'theme-slate';

{_shared_workspace_js(can_edit=can_edit, access_level=access_level)}

    if (!slides || !slides.length) {{
      slides = [{{ id: 1, title: DOC_INFO.title || 'Presentation', subtitle: '', bullets: ['Key point'], notes: '', images: [], tables: [] }}];
    }}

    function setSlideTheme(cls) {{
      slideTheme = cls;
      const c = document.getElementById('slide-canvas');
      if (c) c.className = 'slide-canvas ' + cls;
    }}

    function setSlideZoom(z) {{
      const c = document.getElementById('slide-canvas');
      if (c) c.style.transform = `scale(${{z}})`;
    }}

    function renderSidebar() {{
      const sidebar = document.getElementById('slide-sidebar');
      sidebar.innerHTML = '';
      slides.forEach((s, idx) => {{
        const card = document.createElement('div');
        card.className = `thumb-card ${{idx === activeSlideIdx ? 'active' : ''}}`;
        card.onclick = () => switchSlide(idx);
        const imgTag = (s.images && s.images.length) ? `<div style="font-size:10px;color:var(--primary);margin-top:4px;">ðŸ–¼ï¸ ${{s.images.length}} image(s)</div>` : '';
        card.innerHTML = `
          <div class="thumb-num">${{idx + 1}}</div>
          <div class="thumb-title">${{escWS(s.title || 'Untitled Slide')}}</div>
          <div class="thumb-bullets">${{escWS((s.bullets || []).join(' â€¢ ') || s.subtitle || '')}}</div>
          ${{imgTag}}
        `;
        sidebar.appendChild(card);
      }});
    }}

    function renderActiveSlide() {{
      const s = slides[activeSlideIdx];
      document.getElementById('slide-indicator').innerText = `Slide ${{activeSlideIdx + 1}} of ${{slides.length}}`;
      document.getElementById('canvas-title').innerText = s.title || '';
      document.getElementById('canvas-subtitle').innerText = s.subtitle || '';
      document.getElementById('notes-input').value = s.notes || '';

      const bulletsContainer = document.getElementById('canvas-bullets');
      bulletsContainer.innerHTML = '';
      (s.bullets || []).forEach((b, bIdx) => {{
        const row = document.createElement('div');
        row.className = 'bullet-row';
        const bEdit = CAN_EDIT ? `contenteditable="true" oninput="onBulletChange(${{bIdx}}, this.innerText)"` : `contenteditable="false"`;
        const delB = CAN_EDIT ? `<button class="btn btn-sm" style="padding:1px 6px;font-size:10px;" onclick="removeBullet(${{bIdx}})">âœ•</button>` : '';
        row.innerHTML = `<div class="bullet-dot"></div><div class="bullet-text" ${{bEdit}}>${{escWS(b)}}</div>${{delB}}`;
        bulletsContainer.appendChild(row);
      }});

      const imgGrid = document.getElementById('canvas-images');
      imgGrid.innerHTML = '';
      (s.images || []).forEach((imgItem, iIdx) => {{
        const src = typeof imgItem === 'string' ? imgItem : (imgItem?.data_uri || imgItem?.src || '');
        if (!src) return;
        const wrap = document.createElement('div');
        wrap.className = 'slide-img-wrap';
        const delBtn = CAN_EDIT ? `<button class="slide-img-del" onclick="removeSlideImage(${{iIdx}})">âœ•</button>` : '';
        wrap.innerHTML = `<img src="${{src}}" alt="Slide visual" />${{delBtn}}`;
        imgGrid.appendChild(wrap);
      }});

      const tblWrap = document.getElementById('canvas-tables');
      tblWrap.innerHTML = '';
      (s.tables || []).forEach((tbl, tIdx) => {{
        const table = document.createElement('table');
        tbl.forEach((row, rIdx) => {{
          const tr = document.createElement('tr');
          row.forEach((cell, cIdx) => {{
            const td = document.createElement(rIdx === 0 ? 'th' : 'td');
            td.innerText = cell || '';
            if (CAN_EDIT) {{
              td.contentEditable = 'true';
              td.oninput = () => {{ slides[activeSlideIdx].tables[tIdx][rIdx][cIdx] = td.innerText; triggerDirty(); }};
            }}
            tr.appendChild(td);
          }});
          table.appendChild(tr);
        }});
        tblWrap.appendChild(table);
      }});

      renderSidebar();
    }}

    function switchSlide(idx) {{
      if (idx >= 0 && idx < slides.length) {{ activeSlideIdx = idx; renderActiveSlide(); }}
    }}
    function prevSlide() {{ if (activeSlideIdx > 0) switchSlide(activeSlideIdx - 1); }}
    function nextSlide() {{ if (activeSlideIdx < slides.length - 1) switchSlide(activeSlideIdx + 1); }}
    function onSlideTitleChange(v) {{ if (CAN_EDIT) {{ slides[activeSlideIdx].title = v; triggerDirty(); }} }}
    function onSlideSubtitleChange(v) {{ if (CAN_EDIT) {{ slides[activeSlideIdx].subtitle = v; triggerDirty(); }} }}
    function onSlideNotesChange(v) {{ if (CAN_EDIT) {{ slides[activeSlideIdx].notes = v; triggerDirty(); }} }}
    function onBulletChange(i, v) {{ if (CAN_EDIT && slides[activeSlideIdx].bullets) {{ slides[activeSlideIdx].bullets[i] = v; triggerDirty(); }} }}

    function addBullet() {{
      if (!CAN_EDIT) return;
      slides[activeSlideIdx].bullets = slides[activeSlideIdx].bullets || [];
      slides[activeSlideIdx].bullets.push('New point');
      renderActiveSlide(); triggerDirty();
    }}
    function removeBullet(idx) {{
      if (!CAN_EDIT) return;
      slides[activeSlideIdx].bullets.splice(idx, 1);
      renderActiveSlide(); triggerDirty();
    }}
    function addSlideImage(input) {{
      if (!CAN_EDIT || !input.files || !input.files[0]) return;
      const f = input.files[0];
      const reader = new FileReader();
      reader.onload = (ev) => {{
        if (ev.target && ev.target.result) {{
          slides[activeSlideIdx].images = slides[activeSlideIdx].images || [];
          slides[activeSlideIdx].images.push({{ name: f.name || 'image.png', data_uri: ev.target.result }});
          renderActiveSlide(); triggerDirty();
        }}
      }};
      reader.readAsDataURL(f);
      input.value = '';
    }}
    function removeSlideImage(idx) {{
      if (!CAN_EDIT) return;
      slides[activeSlideIdx].images.splice(idx, 1);
      renderActiveSlide(); triggerDirty();
    }}
    function addSlideTable() {{
      if (!CAN_EDIT) return;
      slides[activeSlideIdx].tables = slides[activeSlideIdx].tables || [];
      slides[activeSlideIdx].tables.push([['Metric', 'Value'], ['Target', '100%']]);
      renderActiveSlide(); triggerDirty();
    }}

    function addSlide() {{
      if (!CAN_EDIT) return;
      const newId = slides.length + 1;
      slides.push({{ id: newId, title: `Slide ${{newId}}`, subtitle: 'Key highlights', bullets: ['Point 1', 'Point 2'], notes: '', images: [], tables: [] }});
      switchSlide(slides.length - 1); triggerDirty();
    }}
    function duplicateSlide() {{
      if (!CAN_EDIT) return;
      const copy = JSON.parse(JSON.stringify(slides[activeSlideIdx]));
      slides.splice(activeSlideIdx + 1, 0, copy);
      switchSlide(activeSlideIdx + 1); triggerDirty();
    }}
    function moveSlide(dir) {{
      if (!CAN_EDIT) return;
      const next = activeSlideIdx + dir;
      if (next < 0 || next >= slides.length) return;
      const tmp = slides[activeSlideIdx];
      slides[activeSlideIdx] = slides[next];
      slides[next] = tmp;
      switchSlide(next); triggerDirty();
    }}
    function deleteCurrentSlide() {{
      if (!CAN_EDIT || slides.length <= 1) return;
      slides.splice(activeSlideIdx, 1);
      activeSlideIdx = Math.max(0, activeSlideIdx - 1);
      renderActiveSlide(); triggerDirty();
    }}

    function triggerDirty() {{
      if (!CAN_EDIT) return;
      isDirty = true;
      document.getElementById('status-dot').className = 'status-dot dirty';
      document.getElementById('status-text').innerText = 'Unsaved changes...';
      if (autoSaveTimer) clearTimeout(autoSaveTimer);
      autoSaveTimer = setTimeout(savePresentation, 4000);
      broadcastEdit();
    }}

    async function savePresentation() {{
      if (!CAN_EDIT) return;
      if (autoSaveTimer) clearTimeout(autoSaveTimer);
      document.getElementById('status-text').innerText = 'Saving version...';
      try {{
        const res = await fetch(`/api/documents/${{DOC_INFO.id}}/collab/save${{AUTH_QS}}`, {{
          method: 'POST', headers: {{ 'Content-Type': 'application/json', ...BASE_HEADERS }},
          body: JSON.stringify({{ slides: slides }})
        }});
        const data = await res.json();
        if (res.ok && data.success) {{
          isDirty = false;
          document.getElementById('status-dot').className = 'status-dot';
          document.getElementById('status-text').innerText = `Saved ${{data.version_number || ''}}`;
          if (data.version_number) document.getElementById('version-badge').innerText = data.version_number;
          showToast(`Saved version ${{data.version_number || ''}} successfully`);
        }} else {{
          document.getElementById('status-text').innerText = data.detail || 'Save error';
        }}
      }} catch (_) {{ document.getElementById('status-text').innerText = 'Save error'; }}
    }}

    function exportPPTX() {{ window.location.href = `/api/documents/${{DOC_INFO.id}}/download${{AUTH_QS}}`; }}

    function startSlideshow() {{
      document.getElementById('fs-modal').className = 'fullscreen-modal active';
      renderFullscreenSlide();
    }}
    function closeSlideshow() {{
      document.getElementById('fs-modal').className = 'fullscreen-modal';
    }}
    function toggleFsNotes() {{
      const n = document.getElementById('fs-notes-box');
      if (n) n.style.display = (n.style.display === 'none') ? 'block' : 'none';
    }}
    function renderFullscreenSlide() {{
      const s = slides[activeSlideIdx];
      document.getElementById('fs-counter').innerText = `Slide ${{activeSlideIdx + 1}} / ${{slides.length}}`;
      document.getElementById('fs-title').innerText = s.title || '';
      document.getElementById('fs-subtitle').innerText = s.subtitle || '';
      const bC = document.getElementById('fs-bullets');
      bC.innerHTML = (s.bullets || []).map(b => `<div style="display:flex;gap:12px;"><span style="color:#F59E0B;">â€¢</span><span>${{escWS(b)}}</span></div>`).join('');
      const iC = document.getElementById('fs-images');
      iC.innerHTML = (s.images || []).map(it => {{ const src = typeof it === 'string' ? it : (it?.data_uri || it?.src || ''); return src ? `<div class="slide-img-wrap"><img src="${{src}}" /></div>` : ''; }}).join('');
      const tC = document.getElementById('fs-tables');
      tC.innerHTML = (s.tables || []).map(tbl => '<table>' + tbl.map((r, ri) => '<tr>' + r.map(c => `<${{ri===0?'th':'td'}}>${{escWS(c)}}</${{ri===0?'th':'td'}}>`).join('') + '</tr>').join('') + '</table>').join('');
      const nb = document.getElementById('fs-notes-box');
      if (nb) nb.innerText = 'ðŸ“ Speaker Notes: ' + (s.notes || 'None');
    }}

    window.addEventListener('keydown', (e) => {{
      const inFs = document.getElementById('fs-modal').classList.contains('active');
      if (e.key === 'F5') {{ e.preventDefault(); startSlideshow(); }}
      else if (inFs) {{
        if (e.key === 'Escape') closeSlideshow();
        else if (e.key === 'ArrowRight' || e.key === ' ') {{ nextSlide(); renderFullscreenSlide(); }}
        else if (e.key === 'ArrowLeft') {{ prevSlide(); renderFullscreenSlide(); }}
        else if (e.key.toLowerCase() === 'n') toggleFsNotes();
      }}
    }});

    let broadcastDebounceTimer = null;
    function broadcastEdit() {{
      if (!CAN_EDIT) return;
      if (broadcastDebounceTimer) clearTimeout(broadcastDebounceTimer);
      broadcastDebounceTimer = setTimeout(() => {{
        if (ws && ws.readyState === WebSocket.OPEN) {{
          ws.send(JSON.stringify({{ type: 'presentation_edit', action: 'update_slide', slides: slides, active_slide: activeSlideIdx }}));
        }}
      }}, 40);
    }}

    let MY_CONN_ID = null;
    function initWebSocket() {{
      const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const wsUrl = `${{proto}}//${{window.location.host}}/api/ws/documents/${{DOC_INFO.id}}?token=${{AUTH_TOKEN}}&client_id=${{encodeURIComponent(CURRENT_USER.id)}}&name=${{encodeURIComponent(CURRENT_USER.name || CURRENT_USER.full_name || 'Collaborator')}}`;
      try {{
        ws = new WebSocket(wsUrl);
        ws.onopen = () => ws.send(JSON.stringify({{ type: 'join', user: CURRENT_USER }}));
        ws.onmessage = (event) => {{
          try {{
            const msg = JSON.parse(event.data);
            if (msg.type === 'init') {{ MY_CONN_ID = msg.my_user ? msg.my_user.conn_id : null; updateUsers(msg.users || []); }}
            else if (msg.type === 'user_joined' || msg.type === 'user_left') updateUsers(msg.users || []);
            else if (msg.type === 'presentation_updated' && msg.conn_id !== MY_CONN_ID && msg.author_id !== CURRENT_USER.id && msg.slides) {{
              slides = msg.slides; renderActiveSlide();
              if (document.getElementById('fs-modal').classList.contains('active')) renderFullscreenSlide();
            }} else if (msg.type === 'saved' && msg.version) {{
              document.getElementById('version-badge').innerText = `v${{msg.version}}.0`;
              document.getElementById('status-text').innerText = `Saved v${{msg.version}}.0`;
              document.getElementById('status-dot').className = 'status-dot';
            }} else if (msg.type === 'version_restored') {{
              clearTimeout(autoSaveTimer);
              isDirty = false;
              showToast(`Document restored to v${{msg.version_number || ''}}. Reloading...`);
              setTimeout(() => window.location.reload(), 450);
            }}
          }} catch (_) {{}}
        }};
        ws.onclose = () => setTimeout(initWebSocket, 2000);
      }} catch (_) {{ setTimeout(initWebSocket, 2000); }}
    }}

    function updateUsers(users) {{
      const avatars = document.getElementById('collab-avatars');
      if (!avatars) return;
      avatars.innerHTML = '';
      (users || []).slice(0, 5).forEach(u => {{
        const d = document.createElement('div');
        d.className = 'collab-avatar';
        d.style.backgroundColor = u.color || '#2563EB';
        d.title = `${{u.name}} (${{u.role}})`;
        d.innerText = (u.name || 'U').charAt(0).toUpperCase();
        avatars.appendChild(d);
      }});
      const oc = document.getElementById('online-count');
      if (oc) oc.innerText = Math.max(1, (users || []).length);
    }}

    renderActiveSlide();
    initWebSocket();
  </script>
</body>
</html>"""


# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
# 3. COLLABORATIVE MEDIA & PDF VIEWERS (Drive Viewer + Comments / History / Share)
# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

def render_collaborative_image_html(
    doc: Dict[str, Any],
    initial_data: Dict[str, Any],
    current_user: Dict[str, Any],
    token: str,
    can_edit: bool = False,
    access_level: str = "viewer"
) -> str:
    doc_id = str(doc.get("id"))
    doc_title = str(doc.get("title") or doc.get("file_name") or "Image")
    file_name = str(doc.get("file_name") or doc_title)
    safe_title = _html.escape(doc_title)
    safe_file_name = _html.escape(file_name)
    file_type = _html.escape((doc.get("file_type") or "IMAGE").upper())
    tok_qs = f"?token={urllib.parse.quote(token)}" if token else ""
    preview_url = f"/api/documents/{doc_id}/preview{tok_qs}"
    download_url = f"/api/documents/{doc_id}/download{tok_qs}"
    can_comment = can_edit or access_level in ("owner", "editor", "commenter")
    is_owner = access_level == "owner"

    user_json = json.dumps(current_user).replace("</script>", "<\\/script>")
    token_json = json.dumps(token or "").replace("</script>", "<\\/script>")
    doc_json = json.dumps({
        "id": doc_id,
        "institute_id": str(doc.get("institute_id") or ""),
        "title": doc_title,
        "file_name": file_name,
        "file_type": file_type,
        "version_number": f"v{doc.get('version_number') or 1}.0",
        "can_edit": can_edit,
        "access_level": access_level
    }).replace("</script>", "<\\/script>")

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>{safe_title} - {BRAND_NAME} Media Viewer</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@400;600;700;800&family=JetBrains+Mono:wght@400;500&display=swap" rel="stylesheet">
  <style>
{_SHARED_WORKSPACE_CSS}
    .media-stage {{
      flex: 1; overflow: auto; display: flex; align-items: center; justify-content: center;
      padding: 28px; background: var(--bg-page);
    }}
    .media-stage img {{
      max-width: 100%; max-height: calc(100vh - 130px); border-radius: 10px;
      box-shadow: var(--shadow-lg); transition: transform 0.15s ease; background: #fff;
    }}
  </style>
</head>
<body>
  <header class="editor-header">
    <div class="header-left">
      <div class="brand-icon" style="background:linear-gradient(135deg,#8B5CF6,#6366F1);">ðŸ–¼ï¸</div>
      <div class="doc-meta">
        <div class="doc-title-row">
          <span class="doc-title" id="doc-title" title="{safe_file_name}">{safe_title}</span>
          <span class="badge-type" style="background:#7C3AED;color:#fff;">{file_type}</span>
          <span class="badge-ver">v{doc.get("version_number") or 1}.0</span>
        </div>
        <div class="save-status"><span class="status-dot"></span><span>{BRAND_NAME} Media Preview</span></div>
      </div>
    </div>
    <div class="header-right">
      <button class="btn" onclick="zoomImage(-0.15)">ðŸ”-</button>
      <button class="btn" onclick="resetImageTransform()">100%</button>
      <button class="btn" onclick="zoomImage(0.15)">ðŸ”+</button>
      <button class="btn" onclick="rotateImage(-90)">â†º</button>
      <button class="btn" onclick="rotateImage(90)">â†»</button>
      {_shared_header_actions_buttons(can_edit)}
      <button class="btn btn-primary" onclick="window.open('{preview_url}', '_blank')">â†— Open Original</button>
      <button class="btn" onclick="window.location.href='{download_url}'">ðŸ“¥ Download</button>
    </div>
  </header>

  <div class="workspace-shell">
    <main class="workspace-main">
      <div class="media-stage">
        <img id="viewer-img" src="{preview_url}" alt="{safe_title}" />
      </div>
    </main>
    {_shared_drawers_and_modal_html(safe_title, can_comment=can_comment, can_edit=can_edit, is_owner=is_owner)}
  </div>

  <script>
    const CAN_EDIT = {"true" if can_edit else "false"};
    const ACCESS_LEVEL = {json.dumps(access_level)};
    const CURRENT_USER = {user_json};
    const DOC_INFO = {doc_json};
    const AUTH_TOKEN = {token_json};
    const AUTH_QS = AUTH_TOKEN ? `?token=${{encodeURIComponent(AUTH_TOKEN)}}` : '';
    const BASE_HEADERS = {{
      ...(AUTH_TOKEN ? {{ 'Authorization': `Bearer ${{AUTH_TOKEN}}` }} : {{}}),
      ...(DOC_INFO.institute_id ? {{ 'X-Institute-Id': DOC_INFO.institute_id }} : {{}})
    }};
{_shared_workspace_js(can_edit=can_edit, access_level=access_level)}
    let scale = 1.0, rot = 0;
    function applyImgTransform() {{
      const img = document.getElementById('viewer-img');
      if (img) img.style.transform = `scale(${{scale}}) rotate(${{rot}}deg)`;
    }}
    function zoomImage(delta) {{ scale = Math.max(0.25, Math.min(4.0, scale + delta)); applyImgTransform(); }}
    function rotateImage(deg) {{ rot = (rot + deg) % 360; applyImgTransform(); }}
    function resetImageTransform() {{ scale = 1.0; rot = 0; applyImgTransform(); }}
  </script>
</body>
</html>"""


def render_collaborative_pdf_html(
    doc: Dict[str, Any],
    initial_data: Dict[str, Any],
    current_user: Dict[str, Any],
    token: str,
    can_edit: bool = False,
    access_level: str = "viewer"
) -> str:
    doc_id = str(doc.get("id"))
    doc_title = str(doc.get("title") or doc.get("file_name") or "Document")
    file_name = str(doc.get("file_name") or f"{doc_title}.pdf")
    safe_title = _html.escape(doc_title)
    safe_file_name = _html.escape(file_name)
    tok_qs = f"?token={urllib.parse.quote(token)}" if token else ""
    preview_url = f"/api/documents/{doc_id}/preview{tok_qs}"
    download_url = f"/api/documents/{doc_id}/download{tok_qs}"
    can_comment = can_edit or access_level in ("owner", "editor", "commenter")
    is_owner = access_level == "owner"

    user_json = json.dumps(current_user).replace("</script>", "<\\/script>")
    token_json = json.dumps(token or "").replace("</script>", "<\\/script>")
    doc_json = json.dumps({
        "id": doc_id,
        "institute_id": str(doc.get("institute_id") or ""),
        "title": doc_title,
        "file_name": file_name,
        "file_type": "PDF",
        "version_number": f"v{doc.get('version_number') or 1}.0",
        "can_edit": can_edit,
        "access_level": access_level
    }).replace("</script>", "<\\/script>")

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>{safe_title} - {BRAND_NAME} PDF Studio</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@400;600;700;800&family=JetBrains+Mono:wght@400;500&display=swap" rel="stylesheet">
  <style>
{_SHARED_WORKSPACE_CSS}
    .pdf-frame {{ flex: 1; border: none; width: 100%; height: 100%; background: #fff; }}
  </style>
</head>
<body>
  <header class="editor-header">
    <div class="header-left">
      <div class="brand-icon" style="background:linear-gradient(135deg,#EF4444,#DC2626);">PDF</div>
      <div class="doc-meta">
        <div class="doc-title-row">
          <span class="doc-title" id="doc-title" title="{safe_file_name}">{safe_title}</span>
          <span class="badge-type" style="background:#EF4444;color:#fff;">PDF</span>
          <span class="badge-ver">v{doc.get("version_number") or 1}.0</span>
        </div>
        <div class="save-status"><span class="status-dot"></span><span>{BRAND_NAME} Interactive PDF Viewer</span></div>
      </div>
    </div>
    <div class="header-right">
      {_shared_header_actions_buttons(can_edit)}
      <button class="btn btn-primary" onclick="window.open('{preview_url}', '_blank')">â†— Open Full Screen</button>
      <button class="btn" onclick="window.location.href='{download_url}'">ðŸ“¥ Download</button>
    </div>
  </header>

  <div class="workspace-shell">
    <main class="workspace-main">
      <iframe class="pdf-frame" src="{preview_url}"></iframe>
    </main>
    {_shared_drawers_and_modal_html(safe_title, can_comment=can_comment, can_edit=can_edit, is_owner=is_owner)}
  </div>

  <script>
    const CAN_EDIT = {"true" if can_edit else "false"};
    const ACCESS_LEVEL = {json.dumps(access_level)};
    const CURRENT_USER = {user_json};
    const DOC_INFO = {doc_json};
    const AUTH_TOKEN = {token_json};
    const AUTH_QS = AUTH_TOKEN ? `?token=${{encodeURIComponent(AUTH_TOKEN)}}` : '';
    const BASE_HEADERS = {{
      ...(AUTH_TOKEN ? {{ 'Authorization': `Bearer ${{AUTH_TOKEN}}` }} : {{}}),
      ...(DOC_INFO.institute_id ? {{ 'X-Institute-Id': DOC_INFO.institute_id }} : {{}})
    }};
{_shared_workspace_js(can_edit=can_edit, access_level=access_level)}
  </script>
</body>
</html>"""


# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
# 4. COLLABORATIVE SPREADSHEET STUDIO (Excel / Google Sheets Style)
# â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

def render_collaborative_spreadsheet_html(
    doc: Dict[str, Any],
    initial_data: Dict[str, Any],
    current_user: Dict[str, Any],
    token: str,
    can_edit: bool = True,
    access_level: str = "editor"
) -> str:
    doc_id = str(doc.get("id"))
    doc_title = str(doc.get("title") or doc.get("file_name") or "Spreadsheet")
    file_name = str(doc.get("file_name") or f"{doc_title}.xlsx")
    safe_title = _html.escape(doc_title)
    safe_file_name = _html.escape(file_name)
    file_type = (doc.get("file_type") or "XLSX").upper()
    version_num = f"v{doc.get('version_number') or 1}.0"
    can_comment = can_edit or access_level in ("owner", "editor", "commenter")
    is_owner = access_level == "owner"

    save_btn_html = (
        '<button class="btn btn-primary" onclick="saveDocument()">ðŸ’¾ Save Sheet</button>'
        if can_edit
        else f'<span class="badge-role">ðŸ‘ï¸ {"Commenter" if access_level == "commenter" else "Viewer"} Mode</span>'
    )
    row_col_tools_html = """
      <button class="tool-btn" onclick="undoSheet()" title="Undo">â†¶</button>
      <button class="tool-btn" onclick="redoSheet()" title="Redo">â†·</button>
      <div class="tool-divider"></div>
      <button class="tool-btn" onclick="toggleCellStyle('b')" title="Bold"><b>B</b></button>
      <button class="tool-btn" onclick="toggleCellStyle('i')" title="Italic"><i>I</i></button>
      <button class="tool-btn" onclick="toggleCellStyle('u')" title="Underline"><u>U</u></button>
      <input type="color" class="tool-color" value="#0F172A" title="Text Color" onchange="setCellStyleProp('fg', this.value)" />
      <input type="color" class="tool-color" value="#FEF08A" title="Fill Color" onchange="setCellStyleProp('bg', this.value)" />
      <div class="tool-divider"></div>
      <button class="tool-btn" onclick="setCellStyleProp('align', 'left')" title="Align Left">â—§</button>
      <button class="tool-btn" onclick="setCellStyleProp('align', 'center')" title="Align Center">â—«</button>
      <button class="tool-btn" onclick="setCellStyleProp('align', 'right')" title="Align Right">â—¨</button>
      <button class="tool-btn" onclick="formatAsCurrency()" title="Format â‚¹">â‚¹</button>
      <button class="tool-btn" onclick="formatAsPercent()" title="Format %">%</button>
      <div class="tool-divider"></div>
      <button class="tool-btn" onclick="sortActiveCol(1)" title="Sort A-Z">Aâ†“Z</button>
      <button class="tool-btn" onclick="sortActiveCol(-1)" title="Sort Z-A">Zâ†“A</button>
      <div class="tool-divider"></div>
      <button class="tool-btn" onclick="addRow()">âž• Row</button>
      <button class="tool-btn" onclick="addCol()">âž• Col</button>
      <button class="tool-btn" onclick="deleteRow()">ðŸ—‘ï¸ Row</button>
      <div class="tool-divider"></div>
    """ if can_edit else '<button class="tool-btn" onclick="sortActiveCol(1)">Aâ†“Z</button><button class="tool-btn" onclick="sortActiveCol(-1)">Zâ†“A</button><div class="tool-divider"></div>'

    formula_readonly = '' if can_edit else 'readonly'
    status_text = f"All changes saved to {BRAND_NAME}" if can_edit else "View Only Mode â€¢ Read Access"
    footer_text = f"{BRAND_NAME} Unified Spreadsheet Engine â€¢ Autosave Active" if can_edit else f"{BRAND_NAME} Unified Spreadsheet Engine â€¢ Read Mode"

    initial_data_json = json.dumps(initial_data).replace("</script>", "<\\/script>")
    user_json = json.dumps(current_user).replace("</script>", "<\\/script>")
    token_json = json.dumps(token or "").replace("</script>", "<\\/script>")
    doc_json = json.dumps({
        "id": doc_id,
        "institute_id": str(doc.get("institute_id") or ""),
        "title": doc_title,
        "file_name": file_name,
        "file_type": file_type,
        "version_number": version_num,
        "can_edit": can_edit,
        "access_level": access_level
    }).replace("</script>", "<\\/script>")

    sheet_css = """
    .formula-bar {
      background: var(--bg-subtle); border-bottom: 1px solid var(--border-color);
      padding: 5px 14px; display: flex; align-items: center; gap: 10px; flex-shrink: 0;
    }
    .cell-address {
      min-width: 64px; text-align: center; background: var(--bg-panel);
      border: 1px solid var(--border-color); border-radius: 6px; padding: 4px 8px;
      font-family: var(--font-mono); font-size: 12px; font-weight: 700; color: var(--primary);
    }
    .formula-fx { font-family: var(--font-mono); font-style: italic; font-weight: 700; color: var(--emerald); font-size: 13px; }
    .formula-input {
      flex: 1; background: var(--bg-panel); border: 1px solid var(--border-color);
      border-radius: 6px; padding: 5px 10px; color: var(--text-primary);
      font-family: var(--font-mono); font-size: 12.5px; outline: none;
    }
    .formula-input:focus { border-color: var(--primary); }

    .grid-container { flex: 1; overflow: auto; background: var(--bg-panel); position: relative; }
    .sheet-table { border-collapse: collapse; table-layout: fixed; font-family: var(--font-mono); font-size: 12.5px; }
    .sheet-table th {
      background: var(--bg-subtle); color: var(--text-secondary); font-weight: 700;
      border: 1px solid var(--border-color); padding: 6px 8px; text-align: center;
      position: sticky; top: 0; z-index: 15; user-select: none; min-width: 110px;
    }
    .sheet-table th:first-child { min-width: 48px; width: 48px; left: 0; z-index: 20; }
    .sheet-table td:first-child, .sheet-table tbody th:first-child { position: sticky; left: 0; z-index: 10; background: var(--bg-subtle); }
    .sheet-table td {
      border: 1px solid var(--border-color); padding: 5px 8px; height: 29px;
      min-width: 110px; outline: none; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
      color: var(--text-primary); background: var(--bg-panel);
    }
    .sheet-table td:focus {
      background: var(--cell-selected); outline: 2px solid var(--primary); outline-offset: -2px; z-index: 5; position: relative;
    }
    .sheet-table tr.frozen-row td { position: sticky; top: 29px; z-index: 12; font-weight: 700; }

    .sheet-tabs-bar {
      background: var(--bg-subtle); border-top: 1px solid var(--border-color);
      padding: 5px 14px; display: flex; align-items: center; gap: 6px; flex-shrink: 0; overflow-x: auto;
    }
    .sheet-tab {
      padding: 5px 13px; border-radius: 7px; font-size: 12px; font-weight: 600; cursor: pointer;
      color: var(--text-secondary); border: 1px solid transparent; background: transparent; white-space: nowrap;
    }
    .sheet-tab.active { background: var(--bg-panel); color: var(--emerald); border-color: var(--border-color); font-weight: 700; }
    """

    add_sheet_btn = '<button class="btn btn-sm" onclick="addNewSheet()">âž• Sheet</button>' if can_edit else ''

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>{safe_title} - {BRAND_NAME} Collaborative Spreadsheet Studio</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@400;500;600;700;800&family=JetBrains+Mono:wght@400;500;600&display=swap" rel="stylesheet">
  <script src="https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js"></script>
  <style>
{_SHARED_WORKSPACE_CSS}
{sheet_css}
  </style>
</head>
<body>

  <header class="editor-header">
    <div class="header-left">
      <div class="brand-icon" style="background:linear-gradient(135deg,#10B981,#059669);">X</div>
      <div class="doc-meta">
        <div class="doc-title-row">
          <span class="doc-title" id="doc-title" title="{safe_file_name}">{safe_title}</span>
          <span class="badge-type" style="background:#059669;color:#fff;">{_html.escape(file_type)}</span>
          <span class="badge-ver" id="version-badge">{_html.escape(version_num)}</span>
        </div>
        <div class="save-status">
          <span class="status-dot" id="status-dot"></span>
          <span id="status-text">{status_text}</span>
        </div>
      </div>
    </div>

    <div class="header-right">
      <div class="online-pill"><span class="status-dot" style="width:6px;height:6px;"></span><span id="online-count">1</span> Live</div>
      <div class="collab-group" id="collab-avatars"></div>
      {_shared_header_actions_buttons(can_edit)}
      <button class="btn" onclick="exportXLSX()">ðŸ“¥ .xlsx</button>
      <button class="btn" onclick="exportCSV()">ðŸ“¥ .csv</button>
      {save_btn_html}
    </div>
  </header>

  <div class="toolbar">
    {row_col_tools_html}
    <input type="text" id="sheet-filter-input" class="tool-select" style="min-width:160px;font-weight:500;" placeholder="ðŸ” Filter rows..." oninput="applyRowFilter(this.value)" />
    <div style="margin-left:auto;font-size:11.5px;color:var(--text-secondary);" id="selection-stats">Ready</div>
  </div>

  <div class="formula-bar">
    <div class="cell-address" id="active-cell-ref">A1</div>
    <div class="formula-fx">fx</div>
    <input type="text" class="formula-input" id="formula-input" {formula_readonly} placeholder="Value or formula (=SUM(A1:A5), =AVERAGE(...), =MIN(...), =MAX(...), =IF(...))" />
  </div>

  <div class="workspace-shell">
    <main class="workspace-main">
      <div class="grid-container">
        <table class="sheet-table" id="sheet-table">
          <thead id="sheet-head"></thead>
          <tbody id="sheet-body"></tbody>
        </table>
      </div>
      <div class="sheet-tabs-bar" id="sheet-tabs">
        {add_sheet_btn}
      </div>
    </main>
    {_shared_drawers_and_modal_html(safe_title, can_comment=can_comment, can_edit=can_edit, is_owner=is_owner)}
  </div>

  <footer class="status-bar">
    <span>{footer_text}</span>
    <span id="footer-stats-right">Click any cell to edit â€¢ Double-click sheet tab to rename</span>
  </footer>

  <script>
    const CAN_EDIT = {"true" if can_edit else "false"};
    const ACCESS_LEVEL = {json.dumps(access_level)};
    const INITIAL_DATA = {initial_data_json};
    const CURRENT_USER = {user_json};
    const DOC_INFO = {doc_json};
    const AUTH_TOKEN = {token_json};
    const AUTH_QS = AUTH_TOKEN ? `?token=${{encodeURIComponent(AUTH_TOKEN)}}` : '';
    const BASE_HEADERS = {{
      ...(AUTH_TOKEN ? {{ 'Authorization': `Bearer ${{AUTH_TOKEN}}` }} : {{}}),
      ...(DOC_INFO.institute_id ? {{ 'X-Institute-Id': DOC_INFO.institute_id }} : {{}})
    }};

    let currentData = (INITIAL_DATA.sheets && INITIAL_DATA.sheets.length) ? INITIAL_DATA.sheets : [{{ name: "Sheet1", data: [["", ""]] }}];
    let activeSheetIdx = 0;
    let selectedRow = 0;
    let selectedCol = 0;
    let isDirty = false;
    let autoSaveTimer = null;
    let ws = null;
    let rowFilterText = '';
    const undoStack = [], redoStack = [];

{_shared_workspace_js(can_edit=can_edit, access_level=access_level)}

    function snapshotUndo() {{
      undoStack.push(JSON.stringify(currentData));
      if (undoStack.length > 35) undoStack.shift();
      redoStack.length = 0;
    }}
    function undoSheet() {{
      if (!CAN_EDIT || !undoStack.length) return;
      redoStack.push(JSON.stringify(currentData));
      currentData = JSON.parse(undoStack.pop());
      renderGrid(); triggerDirty();
    }}
    function redoSheet() {{
      if (!CAN_EDIT || !redoStack.length) return;
      undoStack.push(JSON.stringify(currentData));
      currentData = JSON.parse(redoStack.pop());
      renderGrid(); triggerDirty();
    }}

    function colToLetter(col) {{
      let temp, letter = '';
      while (col >= 0) {{ temp = col % 26; letter = String.fromCharCode(temp + 65) + letter; col = Math.floor(col / 26) - 1; }}
      return letter;
    }}
    function letterToCol(letter) {{
      let col = 0;
      for (let i = 0; i < letter.length; i++) col = col * 26 + (letter.charCodeAt(i) - 64);
      return col - 1;
    }}

    function collectRangeNums(grid, c1, r1, c2, r2) {{
      const nums = [];
      let nonEmpty = 0;
      for (let r = Math.min(r1, r2); r <= Math.max(r1, r2); r++) {{
        for (let c = Math.min(c1, c2); c <= Math.max(c1, c2); c++) {{
          const raw = grid[r] && grid[r][c];
          if (raw !== undefined && String(raw).trim() !== '') {{
            nonEmpty++;
            const val = String(raw).startsWith('=') ? evaluateFormula(raw, grid) : raw;
            const n = parseFloat(String(val).replace(/[â‚¹$,%\\s]/g, ''));
            if (!isNaN(n)) nums.push(n);
          }}
        }}
      }}
      return {{ nums, nonEmpty }};
    }}

    function evaluateFormula(val, grid, depth = 0) {{
      if (typeof val !== 'string' || !val.startsWith('=') || depth > 8) return val;
      const rawExpr = val.substring(1).trim();
      const expr = rawExpr.toUpperCase();
      try {{
        const rngMatch = expr.match(/^(SUM|AVERAGE|AVG|MIN|MAX|COUNT|COUNTA|MEDIAN)\\(([A-Z]+)(\\d+):([A-Z]+)(\\d+)\\)$/);
        if (rngMatch) {{
          const fn = rngMatch[1];
          const {{ nums, nonEmpty }} = collectRangeNums(grid, letterToCol(rngMatch[2]), parseInt(rngMatch[3], 10)-1, letterToCol(rngMatch[4]), parseInt(rngMatch[5], 10)-1);
          if (fn === 'COUNT') return nums.length;
          if (fn === 'COUNTA') return nonEmpty;
          if (!nums.length) return 0;
          if (fn === 'SUM') return Number(nums.reduce((a, b) => a + b, 0).toFixed(4));
          if (fn === 'AVERAGE' || fn === 'AVG') return Number((nums.reduce((a, b) => a + b, 0) / nums.length).toFixed(2));
          if (fn === 'MIN') return Math.min(...nums);
          if (fn === 'MAX') return Math.max(...nums);
          if (fn === 'MEDIAN') {{
            const s = [...nums].sort((a, b) => a - b);
            const m = Math.floor(s.length / 2);
            return s.length % 2 ? s[m] : (s[m-1] + s[m]) / 2;
          }}
        }}
        const roundMatch = expr.match(/^ROUND\\((.+),(\\d+)\\)$/);
        if (roundMatch) {{
          const inner = parseFloat(evaluateFormula('=' + roundMatch[1], grid, depth + 1));
          return isNaN(inner) ? '#VALUE!' : inner.toFixed(parseInt(roundMatch[2], 10));
        }}
        const concatMatch = rawExpr.match(/^CONCAT(?:ENATE)?\\((.+)\\)$/i);
        if (concatMatch) {{
          return concatMatch[1].split(',').map(p => {{
            const s = p.trim();
            if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) return s.slice(1, -1);
            const m = s.toUpperCase().match(/^([A-Z]+)(\\d+)$/);
            if (m) {{
              const rr = parseInt(m[2], 10) - 1, cc = letterToCol(m[1]);
              return (grid[rr] && grid[rr][cc] !== undefined) ? grid[rr][cc] : '';
            }}
            return s;
          }}).join('');
        }}
        const ifMatch = rawExpr.match(/^IF\\(([^,]+),([^,]+),([^)]+)\\)$/i);
        if (ifMatch) {{
          const cond = evaluateFormula('=' + ifMatch[1].trim().replace(/(?<![<>!])=(?!=)/g, '==='), grid, depth + 1);
          const pick = cond ? ifMatch[2].trim() : ifMatch[3].trim();
          return (pick.startsWith('"') && pick.endsWith('"')) ? pick.slice(1, -1) : pick;
        }}
        const resolved = expr.replace(/[A-Z]+\\d+/g, (m) => {{
          const colL = m.match(/[A-Z]+/)[0], rowN = parseInt(m.match(/\\d+/)[0], 10) - 1;
          const raw = grid[rowN] && grid[rowN][letterToCol(colL)];
          const v = (typeof raw === 'string' && raw.startsWith('=')) ? evaluateFormula(raw, grid, depth + 1) : raw;
          const n = parseFloat(String(v || 0).replace(/[â‚¹$,%\\s]/g, ''));
          return isNaN(n) ? 0 : n;
        }});
        if (/^[0-9+\\-*/().<>!=\\s]+$/.test(resolved)) {{
          return Function(`"use strict"; return (${{resolved}})`)();
        }}
      }} catch (_) {{ return "#ERROR!"; }}
      return val;
    }}

    function styleAttrForCell(sheet, r, c) {{
      const st = (sheet.styles || {{}})[`${{r}},${{c}}`] || {{}};
      const parts = [];
      if (st.b || st.bold) parts.push('font-weight:700');
      if (st.i || st.italic) parts.push('font-style:italic');
      if (st.u || st.underline) parts.push('text-decoration:underline');
      if (st.fg || st.color) parts.push(`color:${{st.fg || st.color}}`);
      if (st.bg) parts.push(`background-color:${{st.bg}}`);
      if (st.align) parts.push(`text-align:${{st.align}}`);
      return parts.length ? ` style="${{parts.join(';')}}"` : '';
    }}

    function applyRowFilter(val) {{
      rowFilterText = (val || '').trim().toLowerCase();
      renderGrid();
    }}

    function renderGrid() {{
      const sheet = currentData[activeSheetIdx] || {{ data: [[""]] }};
      const grid = sheet.data || [[""]];
      const colWidths = sheet.col_widths || {{}};
      const freezeRows = Number(sheet.freeze_rows || 0);
      let maxCols = Math.max(8, grid.reduce((mx, row) => Math.max(mx, (row || []).length), 0));
      const rowsCount = Math.max(1, grid.length);

      const thead = document.getElementById('sheet-head');
      let headHtml = '<tr><th>#</th>';
      for (let c = 0; c < maxCols; c++) {{
        const w = colWidths[String(c)] ? ` style="width:${{colWidths[String(c)]}}px;min-width:${{colWidths[String(c)]}}px;"` : '';
        headHtml += `<th${{w}}>${{colToLetter(c)}}</th>`;
      }}
      headHtml += '</tr>';
      thead.innerHTML = headHtml;

      const tbody = document.getElementById('sheet-body');
      let bodyHtml = '';
      const cellEditable = CAN_EDIT ? 'contenteditable="true"' : 'contenteditable="false"';
      for (let r = 0; r < rowsCount; r++) {{
        const rowArr = grid[r] || [];
        if (rowFilterText && r > 0 && !rowArr.some(v => String(v || '').toLowerCase().includes(rowFilterText))) {{
          continue;
        }}
        const trCls = r < freezeRows ? ' class="frozen-row"' : '';
        bodyHtml += `<tr${{trCls}}><th>${{r + 1}}</th>`;
        for (let c = 0; c < maxCols; c++) {{
          const rawVal = (rowArr[c] !== undefined) ? rowArr[c] : '';
          const displayVal = evaluateFormula(rawVal, grid);
          const stAttr = styleAttrForCell(sheet, r, c);
          bodyHtml += `<td ${{cellEditable}}${{stAttr}} data-row="${{r}}" data-col="${{c}}" data-raw="${{escWS(rawVal)}}">${{escWS(String(displayVal))}}</td>`;
        }}
        bodyHtml += '</tr>';
      }}
      tbody.innerHTML = bodyHtml;
      attachCellEvents();
      renderTabs();
      updateColumnStats(selectedCol);
    }}

    function updateColumnStats(c) {{
      const grid = currentData[activeSheetIdx]?.data || [];
      let sum = 0, cnt = 0;
      grid.forEach(row => {{
        const n = parseFloat(String(row?.[c] ?? '').replace(/[â‚¹$,%\\s]/g, ''));
        if (!isNaN(n)) {{ sum += n; cnt++; }}
      }});
      const el = document.getElementById('selection-stats');
      if (el) el.innerText = cnt ? `Col ${{colToLetter(c)}}: Count ${{cnt}} â€¢ Sum ${{sum.toFixed(2)}} â€¢ Avg ${{(sum/cnt).toFixed(2)}}` : `Cell ${{colToLetter(selectedCol)}}${{selectedRow+1}}`;
    }}

    function renderTabs() {{
      const container = document.getElementById('sheet-tabs');
      const addBtn = CAN_EDIT ? '<button class="btn btn-sm" onclick="addNewSheet()">âž• Sheet</button>' : '';
      container.innerHTML = '';
      currentData.forEach((s, idx) => {{
        const btn = document.createElement('div');
        btn.className = `sheet-tab ${{idx === activeSheetIdx ? 'active' : ''}}`;
        btn.innerText = s.name || `Sheet${{idx+1}}`;
        btn.onclick = () => {{ activeSheetIdx = idx; renderGrid(); }};
        if (CAN_EDIT) {{
          btn.ondblclick = () => {{
            const nm = prompt('Rename sheet:', btn.innerText);
            if (nm && nm.trim()) {{ currentData[idx].name = nm.trim(); renderTabs(); triggerDirty(); }}
          }};
        }}
        container.appendChild(btn);
      }});
      if (CAN_EDIT) {{
        const b = document.createElement('button');
        b.className = 'btn btn-sm'; b.innerText = 'âž• Sheet'; b.onclick = addNewSheet;
        container.appendChild(b);
      }}
    }}

    function addNewSheet() {{
      if (!CAN_EDIT) return;
      snapshotUndo();
      currentData.push({{ name: `Sheet${{currentData.length + 1}}`, data: Array.from({{length: 12}}, () => Array(8).fill('')), styles: {{}} }});
      activeSheetIdx = currentData.length - 1;
      renderGrid(); triggerDirty();
    }}

    function toggleCellStyle(prop) {{
      if (!CAN_EDIT) return;
      snapshotUndo();
      const s = currentData[activeSheetIdx];
      s.styles = s.styles || {{}};
      const k = `${{selectedRow}},${{selectedCol}}`;
      s.styles[k] = s.styles[k] || {{}};
      s.styles[k][prop] = !s.styles[k][prop];
      renderGrid(); triggerDirty();
    }}
    function setCellStyleProp(prop, val) {{
      if (!CAN_EDIT) return;
      snapshotUndo();
      const s = currentData[activeSheetIdx];
      s.styles = s.styles || {{}};
      const k = `${{selectedRow}},${{selectedCol}}`;
      s.styles[k] = s.styles[k] || {{}};
      s.styles[k][prop] = val;
      renderGrid(); triggerDirty();
    }}
    function formatAsCurrency() {{
      if (!CAN_EDIT) return;
      const grid = currentData[activeSheetIdx].data;
      const n = parseFloat(grid[selectedRow]?.[selectedCol]);
      if (!isNaN(n)) {{ snapshotUndo(); updateCellValue(selectedRow, selectedCol, 'â‚¹' + n.toLocaleString('en-IN')); renderGrid(); }}
    }}
    function formatAsPercent() {{
      if (!CAN_EDIT) return;
      const grid = currentData[activeSheetIdx].data;
      const n = parseFloat(grid[selectedRow]?.[selectedCol]);
      if (!isNaN(n)) {{ snapshotUndo(); updateCellValue(selectedRow, selectedCol, (n <= 1 ? (n*100).toFixed(1) : n.toFixed(1)) + '%'); renderGrid(); }}
    }}
    function sortActiveCol(dir) {{
      const grid = currentData[activeSheetIdx].data;
      if (grid.length <= 2) return;
      if (CAN_EDIT) snapshotUndo();
      const header = grid[0];
      const body = grid.slice(1).sort((a, b) => {{
        const av = a[selectedCol] ?? '', bv = b[selectedCol] ?? '';
        const an = parseFloat(av), bn = parseFloat(bv);
        if (!isNaN(an) && !isNaN(bn)) return (an - bn) * dir;
        return String(av).localeCompare(String(bv)) * dir;
      }});
      currentData[activeSheetIdx].data = [header, ...body];
      renderGrid();
      if (CAN_EDIT) triggerDirty();
    }}

    function attachCellEvents() {{
      document.querySelectorAll('.sheet-table td').forEach(td => {{
        td.addEventListener('focus', () => {{
          selectedRow = parseInt(td.getAttribute('data-row'), 10);
          selectedCol = parseInt(td.getAttribute('data-col'), 10);
          const rawVal = td.getAttribute('data-raw') || td.innerText;
          document.getElementById('active-cell-ref').innerText = `${{colToLetter(selectedCol)}}${{selectedRow + 1}}`;
          document.getElementById('formula-input').value = rawVal;
          if (CAN_EDIT && rawVal.startsWith('=')) td.innerText = rawVal;
          updateColumnStats(selectedCol);
          broadcastCursor(selectedRow, selectedCol);
        }});
        if (CAN_EDIT) {{
          td.addEventListener('blur', () => {{
            const newVal = td.innerText;
            const prev = td.getAttribute('data-raw') || '';
            if (newVal !== prev) snapshotUndo();
            td.setAttribute('data-raw', newVal);
            updateCellValue(selectedRow, selectedCol, newVal);
            if (newVal.startsWith('=')) td.innerText = evaluateFormula(newVal, currentData[activeSheetIdx].data);
          }});
          td.addEventListener('keydown', (e) => {{
            if (e.key === 'Enter') {{
              e.preventDefault(); td.blur();
              document.querySelector(`td[data-row="${{selectedRow + 1}}"][data-col="${{selectedCol}}"]`)?.focus();
            }} else if (e.key === 'Tab') {{
              e.preventDefault(); td.blur();
              document.querySelector(`td[data-row="${{selectedRow}}"][data-col="${{selectedCol + 1}}"]`)?.focus();
            }}
          }});
        }}
      }});
    }}

    if (CAN_EDIT) {{
      document.getElementById('formula-input').addEventListener('input', (e) => {{
        const val = e.target.value;
        const td = document.querySelector(`td[data-row="${{selectedRow}}"][data-col="${{selectedCol}}"]`);
        if (td) {{
          td.innerText = val;
          td.setAttribute('data-raw', val);
          updateCellValue(selectedRow, selectedCol, val);
        }}
      }});
    }}

    function updateCellValue(r, c, val) {{
      if (!CAN_EDIT) return;
      const grid = currentData[activeSheetIdx].data;
      while (grid.length <= r) grid.push([]);
      while (grid[r].length <= c) grid[r].push('');
      if (grid[r][c] === val) return;
      grid[r][c] = val;
      triggerDirty();
      updateColumnStats(c);
      if (ws && ws.readyState === WebSocket.OPEN) {{
        ws.send(JSON.stringify({{ type: "cell_edit", sheet: activeSheetIdx, row: r, col: c, value: val }}));
      }} else {{
        fetch(`/api/documents/${{DOC_INFO.id}}/collab/edit${{AUTH_QS}}`, {{
          method: 'POST', headers: {{ 'Content-Type': 'application/json', ...BASE_HEADERS }},
          body: JSON.stringify({{ sheet: activeSheetIdx, row: r, col: c, value: val }})
        }}).catch(() => {{}});
      }}
    }}

    function triggerDirty() {{
      if (!CAN_EDIT) return;
      isDirty = true;
      document.getElementById('status-dot').className = 'status-dot dirty';
      document.getElementById('status-text').innerText = 'Unsaved changes...';
      if (autoSaveTimer) clearTimeout(autoSaveTimer);
      autoSaveTimer = setTimeout(saveDocument, 4000);
    }}

    async function saveDocument() {{
      if (!CAN_EDIT) return;
      if (autoSaveTimer) clearTimeout(autoSaveTimer);
      document.getElementById('status-text').innerText = 'Saving version...';
      try {{
        const res = await fetch(`/api/documents/${{DOC_INFO.id}}/collab/save${{AUTH_QS}}`, {{
          method: 'POST', headers: {{ 'Content-Type': 'application/json', ...BASE_HEADERS }},
          body: JSON.stringify({{ sheets: currentData }})
        }});
        const data = await res.json();
        if (res.ok && data.success) {{
          isDirty = false;
          document.getElementById('status-dot').className = 'status-dot';
          document.getElementById('status-text').innerText = `Saved ${{data.version_number || ''}}`;
          if (data.version_number) document.getElementById('version-badge').innerText = data.version_number;
          showToast(`Saved version ${{data.version_number || ''}} successfully`);
        }} else {{
          document.getElementById('status-text').innerText = data.detail || 'Save error';
        }}
      }} catch (_) {{ document.getElementById('status-text').innerText = 'Save error'; }}
    }}

    function addRow() {{
      if (!CAN_EDIT) return;
      snapshotUndo();
      const grid = currentData[activeSheetIdx].data;
      grid.push(new Array(grid[0]?.length || 8).fill(''));
      renderGrid(); triggerDirty();
    }}
    function addCol() {{
      if (!CAN_EDIT) return;
      snapshotUndo();
      currentData[activeSheetIdx].data.forEach(row => row.push(''));
      renderGrid(); triggerDirty();
    }}
    function deleteRow() {{
      if (!CAN_EDIT) return;
      const grid = currentData[activeSheetIdx].data;
      if (grid.length > 1) {{
        snapshotUndo();
        grid.splice(selectedRow, 1);
        selectedRow = Math.max(0, selectedRow - 1);
        renderGrid(); triggerDirty();
      }}
    }}

    function exportXLSX() {{
      const wb = XLSX.utils.book_new();
      currentData.forEach(sheet => {{
        const wsObj = XLSX.utils.aoa_to_sheet(sheet.data);
        XLSX.utils.book_append_sheet(wb, wsObj, sheet.name || 'Sheet1');
      }});
      XLSX.writeFile(wb, `${{DOC_INFO.title || 'spreadsheet'}}.xlsx`);
    }}
    function exportCSV() {{
      const grid = currentData[activeSheetIdx].data;
      const csv = grid.map(r => r.map(c => `"${{String(c).replace(/"/g, '""')}}"`).join(',')).join('\\n');
      const blob = new Blob([csv], {{ type: 'text/csv;charset=utf-8;' }});
      const link = document.createElement('a');
      link.href = URL.createObjectURL(blob);
      link.download = `${{DOC_INFO.title || 'spreadsheet'}}.csv`;
      link.click();
    }}

    function broadcastCursor(r, c) {{
      if (ws && ws.readyState === WebSocket.OPEN) {{
        ws.send(JSON.stringify({{ type: "cursor_move", row: r, col: c, sheet: activeSheetIdx }}));
      }}
    }}

    let MY_CONN_ID = null;
    function initWebSocket() {{
      const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const wsUrl = `${{proto}}//${{window.location.host}}/api/ws/documents/${{DOC_INFO.id}}?token=${{AUTH_TOKEN}}&client_id=${{encodeURIComponent(CURRENT_USER.id)}}&name=${{encodeURIComponent(CURRENT_USER.name || CURRENT_USER.full_name || 'Collaborator')}}`;
      try {{
        ws = new WebSocket(wsUrl);
        ws.onopen = () => ws.send(JSON.stringify({{ type: 'join', user: CURRENT_USER }}));
        ws.onmessage = (event) => {{
          try {{
            const msg = JSON.parse(event.data);
            if (msg.type === 'init') {{ MY_CONN_ID = msg.my_user ? msg.my_user.conn_id : null; updateUsers(msg.users || []); }}
            else if (msg.type === 'user_joined' || msg.type === 'user_left') updateUsers(msg.users || []);
            else if (msg.type === 'cell_updated' && msg.author_id !== CURRENT_USER.id && currentData[msg.sheet]) {{
              currentData[msg.sheet].data[msg.row][msg.col] = msg.value;
              const td = document.querySelector(`td[data-row="${{msg.row}}"][data-col="${{msg.col}}"]`);
              if (td) {{
                td.innerText = evaluateFormula(msg.value, currentData[msg.sheet].data);
                td.setAttribute('data-raw', msg.value);
              }}
            }} else if (msg.type === 'saved' && msg.version) {{
              document.getElementById('version-badge').innerText = `v${{msg.version}}.0`;
              document.getElementById('status-text').innerText = `Saved v${{msg.version}}.0`;
              document.getElementById('status-dot').className = 'status-dot';
            }} else if (msg.type === 'version_restored') {{
              clearTimeout(autoSaveTimer);
              isDirty = false;
              showToast(`Document restored to v${{msg.version_number || ''}}. Reloading...`);
              setTimeout(() => window.location.reload(), 450);
            }}
          }} catch (_) {{}}
        }};
        ws.onclose = () => setTimeout(initWebSocket, 2000);
      }} catch (_) {{ setTimeout(initWebSocket, 2000); }}
    }}

    function updateUsers(users) {{
      const avatars = document.getElementById('collab-avatars');
      if (!avatars) return;
      avatars.innerHTML = '';
      (users || []).slice(0, 5).forEach(u => {{
        const d = document.createElement('div');
        d.className = 'collab-avatar';
        d.style.backgroundColor = u.color || '#2563EB';
        d.title = `${{u.name}} (${{u.role}})`;
        d.innerText = (u.name || 'U').charAt(0).toUpperCase();
        avatars.appendChild(d);
      }});
      const oc = document.getElementById('online-count');
      if (oc) oc.innerText = Math.max(1, (users || []).length);
    }}

    renderGrid();
    initWebSocket();
  </script>
</body>
</html>"""


def render_collaborative_editor_html(
    doc: Dict[str, Any],
    initial_data: Dict[str, Any],
    current_user: Dict[str, Any],
    token: str,
    can_edit: bool = True,
    access_level: str = "editor"
) -> str:
    """Dispatch to format-specific collaborative editor studio."""
    doc_type = initial_data.get("type", "document")
    file_type = (doc.get("file_type") or "DOCX").upper()

    if doc_type == "presentation" or "PPT" in file_type:
        return render_collaborative_presentation_html(doc, initial_data, current_user, token, can_edit, access_level)
    elif doc_type == "image" or any(k in file_type for k in ("PNG", "JPG", "JPEG", "WEBP", "GIF", "IMAGE")):
        return render_collaborative_image_html(doc, initial_data, current_user, token, can_edit, access_level)
    elif doc_type == "pdf" or "PDF" in file_type:
        return render_collaborative_pdf_html(doc, initial_data, current_user, token, can_edit, access_level)
    elif doc_type == "document" or "DOC" in file_type or "TXT" in file_type or "MD" in file_type or "RTF" in file_type:
        return render_collaborative_document_html(doc, initial_data, current_user, token, can_edit, access_level)
    else:
        return render_collaborative_spreadsheet_html(doc, initial_data, current_user, token, can_edit, access_level)
