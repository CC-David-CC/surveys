// Generate current native files with the same builders used in the editor.
import {makePage,makeQuestion,makeSurvey,normalizeSurvey,QUESTION_TYPES} from '../../src/model/survey.js';
import {buildTemplate,TEMPLATES} from '../../src/model/templates/index.js';
const wrap=survey=>({format:'webos-survey',version:1,survey,owner:null,responses:[],locations:[]});
const cases=TEMPLATES.map(t=>({name:'Template '+t.id,doc:wrap(buildTemplate(t))}));
const questions=QUESTION_TYPES.map(({type})=>makeQuestion(type,{id:'q_'+type,title:type+' inspection',required:type!=='statement'}));
const byType=Object.fromEntries(questions.map(q=>[q.type,q]));
const matrix=byType.matrix;
matrix.rows=matrix.rows.map((c,i)=>({...c,id:'row'+i,label:['Roof','Floor'][i]}));
matrix.columns=matrix.columns.slice(0,3).map((c,i)=>({...c,id:'col'+i,label:['Dry','Wet','Blocked'][i],weight:i-1.25}));
byType.single.choices=[{id:'yes',label:'Yes'},{id:'no',label:'No'}];
byType.single.logic={yes:{type:'page',pageId:'pFollow'},no:{type:'disqualify'}};
byType.multi.other.enabled=true;byType.multi.none.enabled=true;
byType.multi.logic={_other:{type:'end'},_none:{type:'page',pageId:'pFollow'}};
byType.text.display={qid:byType.single.id,op:'is',value:'yes'};
const survey=makeSurvey({id:'fieldlog42',title:'Facilities follow-up',pages:[
 makePage({id:'pIntro',title:'Inspection',questions:questions.slice(0,5),logic:{type:'page',pageId:'pFollow'}}),
 makePage({id:'pDetail',title:'Details',questions:questions.slice(5)}),makePage({id:'pFollow',title:'Follow up',logic:{type:'end'}})]});
survey.theme.logo='data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
cases.push({name:'Fourteen types and branch graph',doc:wrap(normalizeSurvey(survey))});
process.stdout.write(JSON.stringify(cases));
