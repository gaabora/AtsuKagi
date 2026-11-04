class SettingsUi {
  static escape(value) {
    return `${value ?? ''}`.replace(/[&<>"']/g, (character) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[character]));
  }

  static fieldMeta(id, label, description = '') {
    return `<label class="field-label" for="${this.escape(id)}">${this.escape(label)}</label>${description ? `<p class="field-description" id="${this.escape(id)}-help">${this.escape(description)}</p>` : ''}`;
  }

  static field(id, label, control, description = '', error = '') {
    return `<div class="ui-field">${this.fieldMeta(id, label, description)}${control}<small class="ui-field-error" id="${this.escape(id)}-error">${this.escape(error)}</small></div>`;
  }

  static dialog(id, title, body, footer, wide = false) {
    return `<div class="app-dialog show ui-dialog"><div class="app-dialog-modal${wide ? ' ui-dialog-wide' : ''}" role="dialog" aria-modal="true" aria-labelledby="${id}-title"><div class="app-dialog-header"><h3 id="${id}-title">${this.escape(title)}</h3></div><div class="app-dialog-body">${body}</div><div class="app-dialog-footer">${footer}</div></div></div>`;
  }

  static hotkeyControl(label, buttonClass, attributes, removeAttributes, assigned) {
    return `<span class="ui-hotkey-control"><button type="button" class="app-btn ${buttonClass}" ${attributes}><span class="hotkey-badge-label">${this.escape(label)}</span></button><button type="button" class="app-btn app-btn-subtle ui-hotkey-remove" ${removeAttributes} aria-label="Remove ${this.escape(label)}" title="Remove hotkey" ${assigned ? '' : 'hidden'}>&times;</button></span>`;
  }

  static confirm(title, text, onConfirm) {
    const previousFocus = document.activeElement;
    const host = document.createElement('div');
    host.innerHTML = this.dialog('settings-confirm', title, `<p>${this.escape(text)}</p><p class="ui-field-error" role="alert"></p>`, '<button type="button" class="app-btn" data-confirm-cancel>Cancel</button><button type="button" class="app-btn app-btn-primary" data-confirm-accept>Remove hotkey</button>');
    const close = () => {
      host.remove();
      if (previousFocus?.isConnected) previousFocus.focus();
    };
    host.addEventListener('keydown', (event) => {
      this.trapModalFocus(host, event);
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        close();
      }
    });
    host.querySelector('[data-confirm-cancel]').addEventListener('click', close);
    host.querySelector('[data-confirm-accept]').addEventListener('click', () => {
      try {
        const result = onConfirm();
        if (result?.ok) close();
        else host.querySelector('[role="alert"]').textContent = result?.error || 'Could not remove the hotkey. Try again.';
      } catch (error) { host.querySelector('[role="alert"]').textContent = error.message; }
    });
    document.body.append(host);
    host.querySelector('[data-confirm-cancel]').focus();
  }

  static dayPicker(selectedDays) {
    const names = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    return `<div class="ui-day-picker" role="group" aria-label="Days of the week">${[1, 2, 3, 4, 5, 6, 0].map((dayIdx) => `<label><input class="app-checkbox" type="checkbox" data-day-value="${dayIdx}" ${selectedDays?.includes(dayIdx) ? 'checked' : ''}><span>${names[dayIdx]}</span></label>`).join('')}</div>`;
  }

  static trapModalFocus(root, event) {
    if (event.key !== 'Tab') return;
    const modal = root.querySelector('[aria-modal="true"]');
    if (!modal) return;
    const controls = [...modal.querySelectorAll('button, input, select, textarea, [tabindex="0"]')].filter((control) => !control.disabled && control.getClientRects().length);
    const first = controls[0];
    const last = controls[controls.length - 1];
    if (!first) return;
    if (!modal.contains(document.activeElement) || (event.shiftKey && document.activeElement === first) || (!event.shiftKey && document.activeElement === last)) {
      event.preventDefault();
      (event.shiftKey ? last : first).focus();
    }
  }

  static weeklyGrid(selection) {
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const headers = Array.from({ length: 24 }, (unusedValue, hour) => `<button type="button" class="ui-week-hour" data-time-hour="${hour}" aria-label="Toggle hour ${hour}">${`${hour}`.padStart(2, '0')}</button>`).join('');
    const rows = names.map((name, dayIdx) => `<button type="button" class="ui-week-day" data-time-day="${dayIdx}">${name}</button>${Array.from({ length: 24 }, (unusedValue, hour) => `<button type="button" class="ui-week-cell${selection[dayIdx][hour] ? ' is-active' : ''}" data-time-day="${dayIdx}" data-time-hour="${hour}" aria-label="${name} ${hour}:00" aria-pressed="${selection[dayIdx][hour]}"></button>`).join('')}`).join('');
    return `<div class="ui-week-grid"><span></span>${headers}${rows}</div>`;
  }

  static prepare(root) {
    root.querySelectorAll('.ui-menu > summary').forEach((summary) => summary.classList.add('app-btn'));
    root.querySelectorAll('.ui-menu-items button').forEach((button) => button.classList.add('app-btn-subtle'));
    root.querySelectorAll('select.app-input-text').forEach((select) => {
      select.classList.remove('app-input-text');
      if (!select.parentElement.classList.contains('app-select-menu')) {
        const wrapper = document.createElement('div');
        wrapper.className = 'app-select-menu';
        select.before(wrapper);
        wrapper.append(select);
      }
    });
    root.querySelectorAll('input[type="checkbox"]:not(.app-switch input)').forEach((input) => input.classList.add('app-checkbox'));
    root.querySelectorAll('button:not(.ui-week-grid button)').forEach((button) => button.classList.add('app-btn'));
    root.querySelectorAll('.setting-row').forEach((row) => {
      const label = row.querySelector('.field-label');
      const control = row.querySelector('input:not([type="hidden"]), select, button[data-hotkey-target]');
      const description = row.querySelector('.field-description');
      if (!label || !control) return;
      if (!control.id) control.id = `${row.querySelector('[id]')?.id || 'setting'}-control`;
      label.htmlFor = control.id;
      if (description) {
        description.id = `${control.id}-help`;
        control.setAttribute('aria-describedby', description.id);
      }
    });
  }
}
