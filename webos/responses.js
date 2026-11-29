import { h } from '../src/lib/dom.js';
import { downloadText, slugify } from '../src/lib/format.js';
import { openDialog } from '../src/lib/ui.js';
import { csvRow } from '../src/analysis/export.js';
import { responseVoided } from './project.js';

const PAGE_SIZE = 25;

export function responseCsv(responses) {
  const lines = [csvRow(['Response ID', 'Submitted UTC', 'Status', 'Outcome', 'Question ID', 'Question at submission', 'Answer'])];
  for (const row of responses) {
    const prefix = [row.id, new Date(row.at).toISOString(), responseVoided(row) ? 'Voided' : 'Active', row.outcome];
    for (const field of row.fields.length ? row.fields : [{}]) {
      lines.push(csvRow([...prefix, field.id, field.label, field.value]));
    }
  }
  return '\ufeff' + lines.join('\r\n') + '\r\n';
}

function button(label, onclick) {
  return h('button', { class: 'btn', type: 'button', onclick }, label);
}

export function openResponses({ rows, title, checkOwner, correct }) {
  checkOwner();
  return openDialog({ title: 'Local responses', wide: true, build: () => {
    let page = 0;
    const filter = h('select', { 'aria-label': 'Response status', onchange: () => { page = 0; render(); } },
      h('option', { value: 'active' }, 'Active'),
      h('option', { value: 'voided' }, 'Voided'),
      h('option', { value: 'all' }, 'All responses'));
    const summary = h('p', { role: 'status' });
    const list = h('div', { class: 'response-list' });
    const exportButton = button('Export CSV', () => {
      checkOwner();
      downloadText(`${slugify(title) || 'survey'}-local-responses.csv`, responseCsv(visibleRows()), 'text/csv;charset=utf-8');
    });
    const previous = button('Previous', () => { page--; render(); });
    const next = button('Next', () => { page++; render(); });
    const visibleRows = () => rows().filter((row) =>
      filter.value === 'all' || responseVoided(row) === (filter.value === 'voided')).reverse();

    function render() {
      const entries = visibleRows();
      page = Math.max(0, Math.min(page, Math.ceil(entries.length / PAGE_SIZE) - 1));
      const from = page * PAGE_SIZE;
      const batch = entries.slice(from, from + PAGE_SIZE);
      summary.textContent = entries.length ? `Showing ${from + 1}–${from + batch.length} of ${entries.length} responses` : 'No responses match this filter.';
      exportButton.disabled = !entries.length;
      previous.disabled = page === 0;
      next.disabled = from + PAGE_SIZE >= entries.length;
      list.replaceChildren(...batch.map((row) => {
        const voided = responseVoided(row);
        const reason = h('input', { class: 'input', type: 'text', maxlength: 300, placeholder: 'Optional reason', 'aria-label': 'Correction reason' });
        const state = voided ? 'Voided' : 'Active';
        const fix = button(voided ? 'Restore response' : 'Void response', () => {
          correct(row.id, voided ? 'restore' : 'void', reason.value);
          render();
          filter.focus();
        });
        return h('section', { class: 'response-entry' },
          h('h3', {}, new Date(row.at).toLocaleString(), ' · ', state),
          row.fields.map((field) => h('p', {}, h('strong', {}, field.label + ' '), field.value)),
          row.corrections?.length ? h('details', {},
            h('summary', {}, 'Correction history'),
            h('ol', {}, row.corrections.map((entry) => h('li', {},
              new Date(entry.at).toLocaleString(), ' · ', entry.action === 'void' ? 'Voided' : 'Restored',
              entry.reason ? ' · ' + entry.reason : '')))) : null,
          h('div', { class: 'response-actions' }, reason, fix));
      }));
    }

    render();
    return {
      body: h('div', {}, h('div', { class: 'response-actions' }, h('label', {}, 'Status ', filter), exportButton), summary, list),
      foot: h('div', { class: 'response-actions' }, previous, next),
    };
  } });
}
