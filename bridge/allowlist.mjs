// The cmux socket methods the phone may call through POST /rpc. Everything
// else is refused with 403: this list is the bridge's security boundary, so
// add a method only when the app needs it, and never one that runs
// arbitrary code, reads arbitrary files or changes cmux's settings.

export const ALLOWED_METHODS = new Set([
  'system.ping',
  'system.tree',
  'system.capabilities',
  'mobile.workspace.list',
  'extension.sidebar.snapshot',
  // terminals
  // A replay with viewport params joins as a phone-sized viewer (only when the
  // user turns on "Fit to phone" for that tab); disconnect gives the size back.
  'terminal.replay',
  'terminal.participant.disconnect',
  'terminal.paste',
  'terminal.scroll',
  'surface.read_text',
  'surface.send_text',
  'surface.send_key',
  'surface.input_state',
  // structure
  'workspace.list',
  'workspace.create',
  'workspace.close',
  'workspace.rename',
  'workspace.select',
  'workspace.status.get',
  'workspace.group.create',
  'workspace.group.add',
  'workspace.group.remove',
  'workspace.group.rename',
  'workspace.group.ungroup',
  'workspace.group.move',
  'workspace.reorder',
  'surface.list',
  'surface.create',
  'surface.close',
  'surface.focus',
  'surface.action',
  'tab.action',
  'pane.list',
  'pane.create',
  // browser (read / navigation; input goes through /browser/* helpers)
  'browser.url.get',
  'browser.get.title',
  'browser.back',
  'browser.forward',
  'browser.reload',
  'browser.navigate',
  'browser.press',
  // notifications & feed
  'notification.list',
  'notification.mark_read',
  'notification.clear',
  'notification.feed.list',
  'feed.list',
]);
