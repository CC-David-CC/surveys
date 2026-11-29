import {expect,test} from 'vitest';
import {makeSurvey,makeQuestion} from '../src/model/survey.js';
import {acceptResponse,decodeProject} from '../webos/project.js';

test('only registered workspace owners can submit or open their response history', () => {
  const survey = makeSurvey(), question = makeQuestion('text',{title:'Bench',required:true});
  survey.pages[0].questions.push(question);
  const guest = {kind:'anonymous',owner:'guest'}, owner = {kind:'registered',owner:'owner-a'};
  const payload = {answers:{[question.id]:'north'}};
  expect(()=>acceptResponse(guest,survey,payload)).toThrow(/signed-in/);
  expect(acceptResponse(owner,survey,{answers:{}}).ok).toBe(false);
  const {row}=acceptResponse(owner,survey,payload);
  const bytes=new TextEncoder().encode(JSON.stringify({format:'webos-survey',version:1,survey,owner:owner.owner,responses:[row]}));
  expect(decodeProject(bytes,owner).responses[0].fields).toEqual([{label:'Bench',value:'north'}]);
  for(const other of [guest,{...owner,owner:'owner-b'}]) expect(()=>decodeProject(bytes,other)).toThrow(/owner/);
});
