import { h } from '../src/lib/dom.js';
import { openDialog } from '../src/lib/ui.js';

const calendars = new Map();
const knownZones = new Map();

export function timeZone(value) {
  if (typeof value !== 'string' || !value.trim() || value.length > 80 || /^[+-]/.test(value.trim())) return null;
  const name = value.trim();
  if (knownZones.has(name)) return knownZones.get(name);
  try {
    const canonical = new Intl.DateTimeFormat('en', { timeZone: name }).resolvedOptions().timeZone;
    if (knownZones.size < 512) knownZones.set(name, canonical);
    return canonical;
  } catch {
    return null;
  }
}

export function validLocation(value) {
  return !!(value && typeof value.id === 'string' && /^[a-z0-9-]{6,40}$/i.test(value.id) &&
    typeof value.name === 'string' && value.name.trim() && value.name.length <= 100 && timeZone(value.timeZone));
}

export function validLocations(locations) {
  return Array.isArray(locations) && locations.length <= 100 &&
    locations.every((location) => validLocation(location) &&
      (location.archived === undefined || typeof location.archived === 'boolean')) &&
    new Set(locations.map((location) => location.id)).size === locations.length &&
    new Set(locations.map((location) => location.name.trim().toLowerCase())).size === locations.length;
}

export function responseDay(row) {
  const zone = row.location?.timeZone || 'UTC';
  let calendar = calendars.get(zone);
  if (!calendar) {
    calendar = new Intl.DateTimeFormat('en', {
      timeZone: zone, calendar: 'iso8601', numberingSystem: 'latn', year: 'numeric', month: '2-digit', day: '2-digit',
    });
    calendars.set(zone, calendar);
  }
  const parts = Object.fromEntries(calendar.formatToParts(row.at).map(({ type, value }) => [type, value]));
  return `${parts.year.padStart(4, '0')}-${parts.month}-${parts.day}`;
}

export function manageLocations(locations, onSave) {
  return openDialog({ title: 'Response locations', build: () => {
    let editing = null;
    let current = locations;
    const list = h('div', { class: 'location-list' });
    const name = h('input', { class: 'input', 'aria-label': 'Location name', maxlength: 100 });
    const zone = h('input', { class: 'input', 'aria-label': 'IANA time zone', maxlength: 80, placeholder: 'Asia/Tokyo' });
    const archived = h('input', { type: 'checkbox' });
    const availability = h('label', {}, archived, ' Archive location');
    const editLabel = h('h3', {});
    const error = h('p', { role: 'alert' });

    function load(location) {
      editing = location;
      name.value = location?.name || '';
      zone.value = location?.timeZone || '';
      archived.checked = location?.archived || false;
      availability.hidden = !location;
      editLabel.textContent = location ? 'Edit location' : 'New location';
      error.textContent = '';
    }

    function renderList() {
      list.replaceChildren(...current.map((location) =>
        h('button', { class: 'btn', type: 'button', onclick: () => load(location) },
          location.name + ' · ' + location.timeZone + (location.archived ? ' · Archived' : ''))));
    }

    const form = h('form', { class: 'location-form', onsubmit(event) {
      event.preventDefault();
      const canonical = timeZone(zone.value);
      const trimmed = name.value.trim();
      if (!trimmed || !canonical) {
        error.textContent = 'Enter a name and a valid IANA time zone.';
        return;
      }
      const value = { id: editing?.id || crypto.randomUUID(), name: trimmed, timeZone: canonical, archived: archived.checked };
      const next = editing ? current.map((location) => location.id === value.id ? value : location) : [...current, value];
      if (!validLocations(next)) {
        error.textContent = 'Use a unique name. A project can have up to 100 locations.';
        return;
      }
      onSave(next);
      current = next;
      load(null);
      renderList();
    } },
    editLabel, h('label', {}, 'Location name', name), h('label', {}, 'IANA time zone', zone), availability,
    h('button', { type: 'submit', class: 'btn' }, 'Save location'), error);

    load(null);
    renderList();
    return { body: h('div', {},
      h('p', {}, 'New responses use the selected location and calendar. Existing responses retain the location name and time zone recorded at entry.'),
      list, h('button', { class: 'btn', type: 'button', onclick: () => { load(null); name.focus(); } }, 'New location'), form) };
  } });
}
