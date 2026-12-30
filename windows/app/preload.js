const { contextBridge, ipcRenderer, webUtils } = require('electron')
contextBridge.exposeInMainWorld('api', {
  call: (name, ...a) => ipcRenderer.invoke('call', name, a),
  on: f => ipcRenderer.on('event', (_, name, data) => f(name, data)),
  pathOf: f => webUtils.getPathForFile(f),
  windows: process.platform === 'win32',
})
