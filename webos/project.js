import {normalizeSurvey,TYPE_BY_ID,publicSnapshot} from '../src/model/survey.js';
import {validateResponse} from '../src/shared/runtime.js';
import {answerText} from '../src/analysis/answers.js';
import { validLocation, validLocations } from './locations.js';

const object = v => v !== null && typeof v === 'object' && !Array.isArray(v);
function requireValue(ok) {
  if (!ok) throw Error('Invalid Surveys project.');
}
export function decodeProject(bytes,identity) {
  const p = JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
  requireValue(p?.format === 'webos-survey' && p.version === 1 && p.survey?.v === 1 &&
    typeof p.survey.title === 'string' && /^[a-z0-9]{6,32}$/i.test(p.survey.id) &&
    Array.isArray(p.survey.pages) && p.survey.pages.length > 0 && p.survey.pages.length <= 200 &&
    Array.isArray(p.responses));
  const ids = new Set();
  for (const page of p.survey.pages) {
    requireValue(Array.isArray(page?.questions) && page.questions.length <= 500);
    for (const part of [page,...page.questions]) {
      requireValue(typeof part?.id === 'string' && /^[a-z_][a-z0-9_]{0,31}$/i.test(part.id) && !ids.has(part.id));
      ids.add(part.id);
    }
    requireValue(page.questions.every(q => Object.hasOwn(TYPE_BY_ID,q.type)));
  }
  if (p.responses.length && (identity.kind !== 'registered' || p.owner !== identity.owner)) {
    throw Error('Responses belong to the signed-in workspace owner.');
  }
  const locations = p.locations === undefined ? [] : p.locations;
  requireValue(validLocations(locations));
  const locationIds = new Set(locations.map((location) => location.id));
  const responseIds = new Set();
  for (const row of p.responses) {
    requireValue(typeof row?.id === 'string' && row.id.length > 0 && row.id.length <= 128 &&
      !responseIds.has(row.id) && validInstant(row.at) && object(row.answers) &&
      Array.isArray(row.fields) && row.fields.every((field) => typeof field?.label === 'string' &&
        typeof field.value === 'string' && (field.id === undefined || idsForField(field.id))) &&
      (row.outcome === undefined || ['complete', 'disqualified'].includes(row.outcome)));
    if (row.location !== undefined) requireValue(validLocation(row.location) && locationIds.has(row.location.id));
    responseIds.add(row.id);
    if (row.corrections === undefined) continue;
    requireValue(Array.isArray(row.corrections) && row.corrections.every((entry, index) =>
      validInstant(entry?.at) && entry.action === (index % 2 ? 'restore' : 'void') &&
      typeof entry.reason === 'string' && entry.reason.length <= 300));
  }
  return {survey:normalizeSurvey(p.survey),responses:p.responses,locations};
}

const idsForField = (value) => typeof value === 'string' && /^[a-z_][a-z0-9_]{0,31}$/i.test(value);
const validInstant = (value) => Number.isFinite(value) && Math.abs(value) <= 8.64e15;

export function requireResponseOwner(identity) {
  if (identity.kind !== 'registered' || !identity.owner) throw Error('Only the signed-in workspace owner can record a response.');
}

export function responseVoided(row) {
  return row.corrections?.at(-1)?.action === 'void';
}

export function correctResponse(identity, row, action, reason = '') {
  requireResponseOwner(identity);
  if (!['void', 'restore'].includes(action) || responseVoided(row) === (action === 'void')) {
    throw Error('This response already has that status.');
  }
  const entry = { at: Date.now(), action, reason: String(reason).trim().slice(0, 300) };
  return { ...row, corrections: [...(row.corrections || []), entry] };
}

export function acceptResponse(identity,survey,payload,locations = []) {
  requireResponseOwner(identity);
  if (!object(payload?.answers)) throw Error('Supply survey answers.');
  const location = payload.locationId ? locations.find((entry) => entry.id === payload.locationId && !entry.archived) : null;
  if (payload.locationId && !location) throw Error('Choose an active response location.');
  const result = validateResponse(publicSnapshot(survey),payload.answers);
  if (!result.ok) return result;
  const fields = survey.pages.flatMap(p => p.questions.filter(q => Object.hasOwn(result.answers,q.id))
    .map(q => ({id:q.id,label:q.title,value:answerText(q,result.answers[q.id])})));
  const outcome = result.outcome === 'disqualify' ? 'disqualified' : 'complete';
  const row = { id: crypto.randomUUID(), at: Date.now(), outcome, answers: result.answers, fields };
  if (location) row.location = { id: location.id, name: location.name, timeZone: location.timeZone };
  return { ok: true, outcome, row };
}

export function designFile(survey) {
  return new TextEncoder().encode(JSON.stringify({format:'webos-survey',version:1,survey,owner:null,responses:[],locations:[]}));
}
