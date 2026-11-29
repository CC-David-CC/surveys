import {mountBinaryStudio} from './binary-studio.mjs';
import manifest from './app.json' with {type:'json'};

export function mount(host) {
  const session = host.session();
  const view = mountBinaryStudio(host,{name:manifest.name,extension:manifest.extension,
    openExtensions:[manifest.extension],browserSession:true,scopedStorage:true});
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
  return view;
}
