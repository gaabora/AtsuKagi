class SettingsSearchController {
  constructor(form, onNavigate) {
    this.form = form;
    this.onNavigate = onNavigate;
    this.state = null;
    this.matches = [];
    this.activeIndex = 0;
    this.root = document.getElementById('settings-search');
    this.input = document.getElementById('settings-search-input');
    this.results = document.getElementById('settings-search-results');
    this.list = document.getElementById('settings-search-list');
    this.input.addEventListener('input', () => this.refresh());
    this.input.addEventListener('focus', () => this.refresh());
    this.root.addEventListener('keydown', (event) => this._onKeyDown(event));
    this.results.addEventListener('click', (event) => {
      const option = event.target.closest('[data-search-index]');
      if (option) this._choose(Number(option.dataset.searchIndex));
    });
    document.addEventListener('pointerdown', (event) => { if (!this.root.contains(event.target)) this.close(); });
    this.root.addEventListener('focusout', (event) => { if (event.relatedTarget && !this.root.contains(event.relatedTarget)) this.close(); });
    document.addEventListener('keydown', (event) => {
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'k' && !document.querySelector('.app-dialog.show')) {
        event.preventDefault();
        this.input.focus();
        this.input.select();
        this.refresh();
      }
    });
  }

  applyState(state) {
    this.state = state;
    this.refresh();
  }

  _normalize(value) {
    return `${value || ''}`.replace(/([a-z])([A-Z])/g, '$1 $2').toLocaleLowerCase().replace(/\bcontrol\b/g, 'ctrl').replace(/\bwindows\b/g, 'win').replace(/\bescape\b/g, 'esc').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
  }

  _entries() {
    const entries = [];
    const usedHotkeys = new Set();
    const addFields = (page, title, sections) => {
      const sectionElement = document.getElementById(`section-${page}`);
      (sections || []).forEach((section) => (section.fields || []).forEach((field) => {
        const input = sectionElement?.querySelector(`[data-key="${CSS.escape(field.key)}"]`);
        const keys = field.control === 'hotkey' && input?.value ? [input.value] : [];
        keys.forEach((hotkey) => usedHotkeys.add(hotkey));
        entries.push({ page, key: field.key, title: field.label || field.key, description: field.description || '', path: `${title} / ${section.title || section.id || ''}`, keys });
      }));
    };
    addFields('general', 'General', this.state?.generalPage?.sections);
    const disabled = new Set((this.state?.plugins?.disabled || []).map((pluginId) => `${pluginId}`.toLowerCase()));
    (this.state?.plugins?.pages || []).forEach((page) => {
      if (page.enabled === false || page.enabled === 0 || disabled.has(`${page.id}`.toLowerCase())) {
        return;
      }
      addFields(`plugin-${page.id}`, page.title || page.id, page.sections);
      (page.actions || []).forEach((action) => {
        const keys = this.form.getHotkeysForAction(action.action);
        keys.forEach((hotkey) => usedHotkeys.add(hotkey));
        entries.push({ page: `plugin-${page.id}`, action: action.action, title: action.label || action.action, description: action.description || '', path: `${page.title || page.id} / ${action.category || 'Actions'}`, keys });
      });
    });
    this.form._hotkeyEntries.forEach((entry) => {
      if (!usedHotkeys.has(entry.hotKey)) entries.push({ page: 'hotkeys', hotkey: entry.hotKey, title: entry.action, description: 'Assigned hotkey', path: 'Hotkeys', keys: [entry.hotKey] });
    });
    return entries;
  }

  refresh() {
    if (document.activeElement !== this.input && this.results.hidden) return;
    let query = this.input.value.trim();
    if (!query || !this.state) { this.close(); return; }
    if (/^[*~$<>^!+#]/.test(query)) query = AK_HumanizeAhkHotkey(query);
    const normalized = this._normalize(query);
    const words = normalized.split(' ').filter(Boolean);
    if (!words.length) { this.close(); return; }
    const ranked = this._entries().map((entry) => {
      const title = this._normalize(entry.title);
      const keys = entry.keys.map((hotkey) => this._normalize(AK_HumanizeAhkHotkey(hotkey)));
      const text = this._normalize(`${entry.title} ${entry.action || ''} ${entry.description} ${entry.path} ${keys.join(' ')}`);
      const modifier = /^[lr]?(ctrl|alt|shift|win)$/;
      const tokens = text.split(' ');
      if (!words.every((word) => tokens.some((token) => token.startsWith(word) || modifier.test(token) && token.slice(1) === word))) return null;
      const shortcutQuery = words.some((word) => modifier.test(word));
      const shortcutMatch = keys.some((hotkey) => words.every((word) => hotkey.split(' ').some((keyWord) => keyWord === word || modifier.test(keyWord) && keyWord.slice(1) === word)));
      if (shortcutQuery && !shortcutMatch) return null;
      const sameKeys = keys.some((hotkey) => hotkey.split(' ').sort().join(' ') === [...words].sort().join(' '));
      return { ...entry, score: (sameKeys ? 1000 : 0) + (title === normalized ? 400 : title.includes(normalized) ? 200 : 0) + words.filter((word) => title.includes(word)).length * 20 };
    }).filter(Boolean).sort((first, second) => second.score - first.score || first.title.localeCompare(second.title));
    this.matches = ranked.slice(0, 20);
    this.activeIndex = 0;
    this.list.innerHTML = this.matches.map((entry, idx) => `<button type="button" role="option" tabindex="-1" class="app-btn app-btn-subtle settings-search-result" id="settings-search-option-${idx}" data-search-index="${idx}" aria-selected="${idx === 0}"><span class="settings-search-result-title">${SettingsUi.escape(entry.title)}</span><span class="settings-search-path">${SettingsUi.escape(entry.path)}</span>${entry.keys.length ? `<span class="settings-search-keys">${SettingsUi.escape(entry.keys.map((hotkey) => AK_HumanizeAhkHotkey(hotkey)).join(' / '))}</span>` : ''}${entry.description ? `<span class="settings-search-description">${SettingsUi.escape(entry.description)}</span>` : ''}</button>`).join('');
    document.getElementById('settings-search-status').textContent = ranked.length ? `${this.matches.length} of ${ranked.length} results. Arrow keys to choose, Enter to open.` : 'No results. Try a key, action name, or a few words from its description.';
    this.results.hidden = false;
    this.input.setAttribute('aria-expanded', 'true');
    this._select(0);
  }

  _select(idx) {
    this.activeIndex = idx;
    this.results.querySelectorAll('[data-search-index]').forEach((option, optionIdx) => option.setAttribute('aria-selected', optionIdx === idx));
    if (this.matches.length) {
      this.input.setAttribute('aria-activedescendant', `settings-search-option-${idx}`);
      document.getElementById(`settings-search-option-${idx}`)?.scrollIntoView({ block: 'nearest' });
    } else this.input.removeAttribute('aria-activedescendant');
  }

  _onKeyDown(event) {
    if (event.key === 'Escape') {
      event.preventDefault();
      this.input.focus();
      this.close();
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      if (this.results.hidden) this.refresh();
      else if (this.matches.length) this._select((this.activeIndex + (event.key === 'ArrowDown' ? 1 : -1) + this.matches.length) % this.matches.length);
    } else if (event.key === 'Enter' && event.target === this.input && !this.results.hidden && this.matches.length) {
      event.preventDefault();
      this._choose(this.activeIndex);
    }
  }

  _choose(idx) {
    const result = this.matches[idx];
    if (!result) return;
    this.close();
    this.onNavigate(result);
  }

  close() {
    this.results.hidden = true;
    this.input.setAttribute('aria-expanded', 'false');
    this.input.removeAttribute('aria-activedescendant');
    document.getElementById('settings-search-status').textContent = '';
  }
}
