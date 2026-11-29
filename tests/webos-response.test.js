import {expect,test} from 'vitest';
import {makeSurvey,makeQuestion} from '../src/model/survey.js';
import {acceptResponse,correctResponse,decodeProject,responseVoided} from '../webos/project.js';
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
