import '../src/styles/tokens.css';
import '../src/styles/base.css';
import '../src/styles/components.css';
import '../src/styles/app.css';
import './editor.css';
import {h} from '../src/lib/dom.js';
import {openDialog} from '../src/lib/ui.js';
import {makeSurvey,publicSnapshot} from '../src/model/survey.js';
import {createSession} from '../src/data/session.js';
import {mount as mountBuilder} from '../src/views/builder/index.js';
import {mountSurvey} from '../src/respond/render.js';
import {decodeProject,acceptResponse,correctResponse,requireResponseOwner,designFile} from './project.js';
import {openResponses} from './responses.js';
import {manageLocations} from './locations.js';

const root = document.getElementById('app');
let identity, checkCurrent, session, builder, responses, locations, revision, clean;
const tools = h('header',{class:'survey-tools'});
const body = h('main',{class:'survey-body'});
root.replaceChildren(tools,body);
const button = (name,onclick) => h('button',{class:'btn',type:'button',onclick},name);
function checkOwner() {
  checkCurrent();
  requireResponseOwner(identity);
}

const results = button('Responses', () => openResponses({
  rows: () => responses,
  title: session.survey.title,
  locations,
  checkOwner,
  correct(id, action, reason) {
    checkOwner();
    const index = responses.findIndex((row) => row.id === id);
    if (index < 0) throw Error('This response no longer exists.');
    responses[index] = correctResponse(identity, responses[index], action, reason);
    revision++;
  },
}));

function submitResponse(payload) {
  checkCurrent();
  const result = acceptResponse(identity,session.survey,payload,locations);
  if (!result.ok) return result;
  responses.push(result.row);
  revision++;
  results.textContent = 'Responses ('+responses.length+')';
  return {ok:true,outcome:result.outcome};
}
function record() {
  checkOwner();
  const survey = publicSnapshot(session.survey);
  survey.options.thankYou = {...survey.options.thankYou,redirect:''};
  openDialog({title:'Record a local response',full:true,build:() => {
    const host = h('div',{class:'scroll'});
    const choices = locations.filter((location) => !location.archived);
    const pick = h('select', { 'aria-label': 'Response location' },
      h('option', { value: '' }, 'No location'),
      choices.map((location) => h('option', { value: location.id }, location.name)));
    mountSurvey(host,{survey,onSubmit:(payload) => submitResponse({ ...payload, locationId: pick.value })});
    return {body:h('div', {},
      choices.length ? h('label', { class: 'record-location' }, 'Response location ', pick) : null,
      host)};
  }});
}

function editLocations() {
  checkOwner();
  manageLocations(locations, (next) => {
    checkOwner();
    locations = next;
    revision++;
  });
}

async function open(project) {
  await builder?.unmount();
  body.replaceChildren();
  responses = project?.responses || [];
  locations = project?.locations || [];
  session = createSession({survey:project?.survey || makeSurvey(),repo:{async saveSurvey() {}}});
  revision = clean = 0;
  session.subscribe((doc,change)=>{if (['edit','undo','redo'].includes(change.type)) revision++;});
  const frame = {setActions(actions) {
    tools.replaceChildren(...actions);
    if (identity.kind === 'registered') {
      results.textContent = 'Responses ('+responses.length+')';
      tools.append(button('Record response',record),results,button('Locations',editLocations));
    }
  }};
  builder = await mountBuilder(body,{app:{webos:true},session,sid:session.survey.id,frame});
}
window.webosProject = Object.freeze({
  workspace_ready:()=>true,
  async startSession(value,check) {
    if (identity) throw Error('The survey session is already bound.');
    identity = value;checkCurrent = check;await open(null);
  },
  submitResponse,
  project_identity:()=>session.survey.id,
  project_dirty:()=>revision !== clean,
  async open_project(name,bytes) {await open(decodeProject(bytes,identity));return true;},
  async import_project(bytes) {
    checkCurrent();
    await open(decodeProject(bytes,identity));
    revision++;
    return true;
  },
  export_design() {
    checkCurrent();
    return {name:'Questionnaire design.survey',bytes:designFile(session.survey)};
  },
  project_snapshot() {
    const project = {format:'webos-survey',version:1,survey:session.survey,owner:responses.length ? identity.owner : null,responses,locations};
    return {bytes:new TextEncoder().encode(JSON.stringify(project)),revision:String(revision)};
  },
  project_saved(value) {clean=Number(value);return clean===revision;},
  take_file_request:()=>null,
});
