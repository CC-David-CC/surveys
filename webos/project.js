import {normalizeSurvey,TYPE_BY_ID,publicSnapshot} from '../src/model/survey.js';
import {validateResponse} from '../src/shared/runtime.js';
import {answerText} from '../src/analysis/answers.js';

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
  for (const row of p.responses) {
    requireValue(typeof row?.id === 'string' && Number.isFinite(row.at) && object(row.answers) &&
      Array.isArray(row.fields) && row.fields.every(f=>typeof f?.label === 'string' && typeof f.value === 'string'));
  }
  return {survey:normalizeSurvey(p.survey),responses:p.responses};
}

export function acceptResponse(identity,survey,payload) {
  if (identity.kind !== 'registered' || !identity.owner) throw Error('Only the signed-in workspace owner can record a response.');
  if (!object(payload?.answers)) throw Error('Supply survey answers.');
  const result = validateResponse(publicSnapshot(survey),payload.answers);
  if (!result.ok) return result;
  const fields = survey.pages.flatMap(p => p.questions.filter(q => Object.hasOwn(result.answers,q.id))
    .map(q => ({label:q.title,value:answerText(q,result.answers[q.id])})));
  return {ok:true,outcome:result.outcome === 'disqualify' ? 'disqualified' : 'complete',
    row:{id:crypto.randomUUID(),at:Date.now(),answers:result.answers,fields}};
}
