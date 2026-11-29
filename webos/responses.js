import { h } from '../src/lib/dom.js';
import { downloadText, slugify } from '../src/lib/format.js';
import { openDialog } from '../src/lib/ui.js';
import { csvRow } from '../src/analysis/export.js';
import { responseVoided } from './project.js';
import { responseDay } from './locations.js';

const PAGE_SIZE = 25;

export function responseCsv(responses) {
  const lines = [csvRow(['Response ID', 'Submitted UTC', 'Status', 'Outcome', 'Question ID', 'Question at submission', 'Answer',
    'Location ID', 'Location at submission', 'Time zone at submission', 'Local date'])];
  for (const row of responses) {
    const prefix = [row.id, new Date(row.at).toISOString(), responseVoided(row) ? 'Voided' : 'Active', row.outcome];
    const location = [row.location?.id, row.location?.name, row.location?.timeZone || 'UTC', responseDay(row)];
    for (const field of row.fields.length ? row.fields : [{}]) {
      lines.push(csvRow([...prefix, field.id, field.label, field.value, ...location]));
    }
  }
  return '\ufeff' + lines.join('\r\n') + '\r\n';
}

function button(label, onclick) {
  return h('button', { class: 'btn', type: 'button', onclick }, label);
}

export function openResponses({ rows, title, locations = [], checkOwner, correct }) {
  checkOwner();
  return openDialog({ title: 'Local responses', wide: true, build: () => {
    let page = 0;
    const refilter = () => { page = 0; render(); };
    const filter = h('select', { 'aria-label': 'Response status', onchange: refilter },
      h('option', { value: 'active' }, 'Active'),
      h('option', { value: 'voided' }, 'Voided'),
      h('option', { value: 'all' }, 'All responses'));
    const location = h('select', { 'aria-label': 'Report location', onchange: refilter },
      h('option', { value: '' }, 'All locations'), h('option', { value: '@none' }, 'No location'),
      locations.map((site) => h('option', { value: site.id }, site.name + (site.archived ? ' (archived)' : ''))));
    const since = h('input', { type: 'date', 'aria-label': 'Local date from', onchange: refilter });
    const until = h('input', { type: 'date', 'aria-label': 'Local date to', onchange: refilter });
    const scope = h('p', { class: 'response-scope' });
    const totals = h('p', { class: 'response-totals' });
    const summary = h('p', { role: 'status' });
    const chosenQuestion = h('select', { 'aria-label': 'Question to summarize', onchange: paintAnswers });
    const questionResults = h('div', { class: 'answer-counts' });
    const analysis = h('details', { ontoggle: () => { if (analysis.open) paintQuestions(); } },
      h('summary', {}, 'Answer counts'), h('label', {}, 'Question ', chosenQuestion), questionResults);
    let reportEntries = [];
    const questionId = (field) => JSON.stringify([field.id, field.label]);

    function paintQuestions() {
      const selected = chosenQuestion.value;
      const labels = new Map();
      for (const row of reportEntries) {
        for (const field of row.fields) labels.set(questionId(field), field.label);
      }
      chosenQuestion.replaceChildren(h('option', { value: '' }, 'Choose a recorded question'),
        ...[...labels].map(([id, label]) => h('option', { value: id }, label || 'Untitled question')));
      chosenQuestion.value = labels.has(selected) ? selected : '';
      chosenQuestion.disabled = !labels.size;
      paintAnswers();
    }

    function paintAnswers() {
      const counts = new Map();
      let total = 0;
      if (chosenQuestion.value) {
        for (const row of reportEntries) {
          const field = row.fields.find((item) => questionId(item) === chosenQuestion.value);
          if (!field) continue;
          total++;
          counts.set(field.value, (counts.get(field.value) || 0) + 1);
        }
      }
      const ordered = [...counts].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
      questionResults.replaceChildren(...(total ? [
        h('p', {}, `${total} recorded answer${total === 1 ? '' : 's'} · ${counts.size} distinct`),
        h('ul', {}, ordered.slice(0, 12).map(([answer, count]) =>
          h('li', {}, answer || '(Blank)', ' · ', String(count)))),
        ordered.length > 12 ? h('p', {}, 'The CSV includes every recorded answer.') : null,
      ].filter(Boolean) : [h('p', {}, 'Choose a question to count exact recorded answers.')]));
    }
    const list = h('div', { class: 'response-list' });
    const exportButton = button('Export CSV', () => {
      checkOwner();
      downloadText(`${slugify(title) || 'survey'}-local-responses.csv`, responseCsv(visibleRows()), 'text/csv;charset=utf-8');
    });
    const previous = button('Previous', () => { page--; render(); });
    const next = button('Next', () => { page++; render(); });
    const visibleRows = () => {
      if (since.value && until.value && since.value > until.value) return [];
      return rows().filter((row) => {
        if (filter.value !== 'all' && responseVoided(row) !== (filter.value === 'voided')) return false;
        if (location.value && location.value !== (row.location?.id || '@none')) return false;
        if (!since.value && !until.value) return true;
        const day = responseDay(row);
        return (!since.value || day >= since.value) && (!until.value || day <= until.value);
      }).reverse();
    };

    function render() {
      const entries = visibleRows();
      reportEntries = entries;
      if (analysis.open) paintQuestions();
      page = Math.max(0, Math.min(page, Math.ceil(entries.length / PAGE_SIZE) - 1));
      const from = page * PAGE_SIZE;
      const batch = entries.slice(from, from + PAGE_SIZE);
      scope.textContent = since.value && until.value && since.value > until.value
        ? 'Choose a start date on or before the end date.'
        : 'Date filters use the time zone recorded with each response. Responses without a location use UTC.';
      let voidedCount = 0;
      let completeCount = 0;
      let disqualifiedCount = 0;
      for (const row of entries) {
        if (responseVoided(row)) voidedCount++;
        else if (row.outcome === 'complete') completeCount++;
        else if (row.outcome === 'disqualified') disqualifiedCount++;
      }
      const unclassified = entries.length - voidedCount - completeCount - disqualifiedCount;
      totals.textContent = `${completeCount} completed · ${disqualifiedCount} disqualified · ${voidedCount} voided${unclassified ? ` · ${unclassified} without outcome` : ''}`;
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
          h('h3', {}, responseDay(row), ' · ', state),
          h('p', { class: 'response-location' }, row.location
            ? `${row.location.name} · ${row.location.timeZone}`
            : 'No location · UTC', ' · ', h('time', { datetime: new Date(row.at).toISOString() }, new Date(row.at).toISOString())),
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
      body: h('div', {}, h('div', { class: 'response-actions' },
        h('label', {}, 'Status ', filter), h('label', {}, 'Location ', location),
        h('label', {}, 'From ', since), h('label', {}, 'To ', until), exportButton),
      scope, totals, analysis, summary, list),
      foot: h('div', { class: 'response-actions' }, previous, next),
    };
  } });
}
