import {createAppProjectStore, mountBinaryStudio} from './binary-studio.mjs';
import manifest from './app.json' with {type:'json'};

const projectStore = createAppProjectStore({resource:manifest.id, name:manifest.name, maxBytes:128*1024*1024});

export function mount(host) {
  const session = host.session();
  const view = mountBinaryStudio(host,{name:manifest.name,extension:manifest.extension,
    openExtensions:[manifest.extension],browserSession:true,scopedStorage:true,projectStore,
    fileExport:{direct:true,label:'Export design',title:'Save questionnaire design',extension:manifest.extension,
      mime:'application/json',take:'export_design'}});
  view.execute = async (command,args) => {
    if (command !== 'submitResponse') throw Error('Unknown Surveys command.');
    if (session.public.kind !== 'registered' || host.session() !== session ||
        host.storage.workspaceOwner() !== session.public.sub || host.signal.aborted) {
      throw Error('Only the signed-in workspace owner can record a response.');
    }
    await view.ready;
    const iframe = view.element.querySelector('iframe');
    if (!iframe.isConnected || iframe.inert) throw Error('Surveys is busy or closed.');
    return iframe.contentWindow.webosProject.submitResponse(args);
  };
  if (session.public.kind === 'registered') {
    const controller = new AbortController();
    const dispose = view.dispose;
    view.dispose = () => {controller.abort();dispose();};
    view.ready.then(async () => {
      const context = await host.storage.workspaceFileContext();
      if (!context.valid() || controller.signal.aborted) return;
      const {installTeamProjects} = await import('./team-projects.mjs');
      await installTeamProjects(view,context,controller.signal,manifest);
    }).catch(error => {
      if (!controller.signal.aborted && ![403,404].includes(error.status)) console.warn('Survey team controls unavailable.',error.message);
    });
  }
  return view;
}
