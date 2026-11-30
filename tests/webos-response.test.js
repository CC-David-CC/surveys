import {expect,test} from 'vitest';
import {makeSurvey,makeQuestion} from '../src/model/survey.js';
import {acceptResponse,correctResponse,decodeProject,designFile,responseVoided} from '../webos/project.js';
import {responseCsv} from '../webos/responses.js';

test('only registered workspace owners can submit or open their response history', () => {
  const survey = makeSurvey(), question = makeQuestion('text',{title:'Bench',required:true});
  survey.pages[0].questions.push(question);
  const guest = {kind:'anonymous',owner:'guest'}, owner = {kind:'registered',owner:'owner-a'};
  const payload = {answers:{[question.id]:'north'}};
  expect(()=>acceptResponse(guest,survey,payload)).toThrow(/signed-in/);
  expect(acceptResponse(owner,survey,{answers:{}}).ok).toBe(false);
  const {row}=acceptResponse(owner,survey,payload);
  const bytes=new TextEncoder().encode(JSON.stringify({format:'webos-survey',version:1,survey,owner:owner.owner,responses:[row]}));
  expect(decodeProject(bytes,owner).responses[0].fields).toEqual([{id:question.id,label:'Bench',value:'north'}]);
  for(const other of [guest,{...owner,owner:'owner-b'}]) expect(()=>decodeProject(bytes,other)).toThrow(/owner/);
});


test('recovers a voided response with its historical question label and correction history', () => {
  const survey = makeSurvey();
  const question = makeQuestion('text', { title: 'Original label', required: true });
  survey.pages[0].questions.push(question);
  const owner = { kind: 'registered', owner: 'owner-a' };
  const guest = { kind: 'anonymous', owner: 'guest' };
  const { row } = acceptResponse(owner, survey, { answers: { [question.id]: '=2+2' } });

  expect(() => correctResponse(guest, row, 'void')).toThrow(/signed-in/);
  const voided = correctResponse(owner, row, 'void', 'Retest');
  expect(responseVoided(voided)).toBe(true);
  expect(() => correctResponse(owner, voided, 'void')).toThrow(/already/);
  const restored = correctResponse(owner, voided, 'restore', 'Confirmed');
  expect(responseVoided(restored)).toBe(false);
  expect(restored.answers).toEqual(row.answers);

  question.title = 'Replacement label';
  const project = { format: 'webos-survey', version: 1, survey, owner: owner.owner, responses: [restored] };
  const encode = (data) => new TextEncoder().encode(JSON.stringify(data));
  const reopened = decodeProject(encode(project), owner);
  expect(reopened.survey.pages[0].questions[0].title).toBe('Replacement label');
  expect(reopened.responses[0].corrections.map((entry) => [entry.action, entry.reason])).toEqual([
    ['void', 'Retest'], ['restore', 'Confirmed'],
  ]);
  const report = responseCsv(reopened.responses);
  expect(report).toContain("Original label,'=2+2");
  expect(report).not.toContain('Replacement label');
  expect(responseCsv([voided])).toContain(',Voided,complete,');
  expect(() => decodeProject(encode({ ...project, responses: [row, row] }), owner)).toThrow(/Invalid Surveys project/);
  expect(() => decodeProject(encode({ ...project, responses: [{ ...row, corrections: [{ action: 'restore', at: Date.now(), reason: '' }] }] }), owner)).toThrow(/Invalid Surveys project/);
});

test('uses each recorded location calendar after renames and rejects malformed locations', async () => {
  const { responseDay } = await import('../webos/locations.js');
  const survey = makeSurvey();
  const q = makeQuestion('text', { title: 'Observation', required: true });
  survey.pages[0].questions.push(q);
  const owner = { kind: 'registered', owner: 'owner-a' };
  const tokyo = { id: 'tokyo-1', name: 'Tokyo', timeZone: 'Asia/Tokyo' };
  const losAngeles = { id: 'los-angeles-1', name: 'Los Angeles', timeZone: 'America/Los_Angeles' };
  const locations = [tokyo, losAngeles];
  const payload = { answers: { [q.id]: 'inspection' } };
  expect(() => acceptResponse(owner, survey, { ...payload, locationId: 'missing' }, locations)).toThrow(/active response location/);
  expect(() => acceptResponse(owner, survey, { ...payload, locationId: tokyo.id }, [{ ...tokyo, archived: true }])).toThrow(/active response location/);
  const at = Date.parse('2026-10-31T23:00:00.000Z');
  const responses = locations.map((location) => ({
    ...acceptResponse(owner, survey, { ...payload, locationId: location.id }, locations).row,
    at,
  }));
  const renamed = [{ ...tokyo, name: 'East office', timeZone: 'UTC' }, losAngeles];
  const project = { format: 'webos-survey', version: 1, survey, owner: owner.owner, locations: renamed, responses };
  const encode = (data) => new TextEncoder().encode(JSON.stringify(data));
  const reopened = decodeProject(encode(project), owner);
  expect(reopened.responses.map(responseDay)).toEqual(['2026-11-01', '2026-10-31']);
  expect(responseCsv(reopened.responses)).toContain('tokyo-1,Tokyo,Asia/Tokyo,2026-11-01');
  expect(responseCsv(reopened.responses)).toContain('los-angeles-1,Los Angeles,America/Los_Angeles,2026-10-31');
  expect(() => decodeProject(encode({ ...project, locations: [losAngeles] }), owner)).toThrow(/Invalid Surveys project/);
  expect(() => decodeProject(encode({ ...project, locations: [{ ...tokyo, timeZone: 'Unknown/Zone' }, losAngeles] }), owner)).toThrow(/Invalid Surveys project/);
  expect(() => decodeProject(encode({ ...project, locations: [tokyo, { ...losAngeles, name: 'TOKYO' }] }), owner)).toThrow(/Invalid Surveys project/);
});

test('design copy preserves the editable questions and logo and opens in a different workspace', () => {
  const survey=makeSurvey();
  survey.pages[0].questions.push(makeQuestion('text',{title:'Which bench?',required:true}));
  survey.theme.logo='data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
  const owner={kind:'registered',owner:'manager'};
  const location={id:'site-123',name:'Private workshop',timeZone:'Asia/Tokyo'};
  const qid=survey.pages[0].questions[0].id;
  const result=acceptResponse(owner,survey,{answers:{[qid]:'Private bench'},locationId:location.id},[location]);
  const row=correctResponse(owner,result.row,'void','Private reason');
  const original={format:'webos-survey',version:1,survey,owner:'manager',locations:[location],responses:[row]};
  const before=JSON.stringify(original);
  const project=decodeProject(new TextEncoder().encode(before),owner);
  const bytes=designFile(project.survey);
  expect(JSON.parse(new TextDecoder().decode(bytes))).toEqual({
    format:'webos-survey',version:1,survey:project.survey,owner:null,responses:[],locations:[],
  });
  const other=decodeProject(bytes,{kind:'registered',owner:'worker'});
  expect(other.survey.theme.logo).toBe(survey.theme.logo);
  expect(other.survey.pages[0].questions[0].id).toBe(qid);
  expect(other.responses).toEqual([]);
  expect(other.locations).toEqual([]);
  expect(JSON.stringify(original)).toBe(before);
});
