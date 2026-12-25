const { app, BrowserWindow, session, shell, ipcMain, dialog } = require('electron');
const fs = require('fs');
const path = require('path');

const AD_HOSTS = ['doubleclick.net','googlesyndication.com','googleadservices.com','adservice.google.com','amazon-adsystem.com','ads.yahoo.com','adnxs.com','criteo.com','taboola.com','outbrain.com','scorecardresearch.com','hotjar.com','clarity.ms','facebook.net','connect.facebook.net','analytics.twitter.com','ads.twitter.com','ads.linkedin.com','bat.bing.com','mc.yandex.ru','umeng.com','cnzz.com','51.la','hm.baidu.com','pos.baidu.com','cpro.baidu.com','tanx.com','alimama.com','adsense','pagead','adserver','tracking','analytics.'];

let win;
function createWindow() {
  win = new BrowserWindow({
    width: 1280, height: 820, title: 'Nikari', backgroundColor: '#ffffff', show: true,
    icon: path.join(__dirname, 'icon.ico'),
    webPreferences: { nodeIntegration: true, contextIsolation: false, webviewTag: true }
  });
  win.setMenuBarVisibility(false);
  win.loadFile('index.html');
  // 外部协议（跳 App）先询问
  win.webContents.on('will-navigate', (e, url) => {
    if (!/^https?:|^file:|^about:|^data:/.test(url)) {
      e.preventDefault();
      dialog.showMessageBox(win, { type:'question', buttons:['打开','留在网页'], defaultId:1, message:'这个链接想跳到其他 App，打开吗？' })
        .then(r => { if (r.response === 0) shell.openExternal(url); });
    }
  });
}

app.on('web-contents-created', (e, contents) => {
  if (contents.getType() === 'webview') {
    contents.setWindowOpenHandler(({ url }) => {
      if (/^https?:/.test(url)) { if (win) win.webContents.send('open-tab', url); }
      else if (win) dialog.showMessageBox(win, { type:'question', buttons:['打开','留在网页'], defaultId:1, message:'这个链接想跳到其他 App，打开吗？' }).then(r => { if (r.response === 0) shell.openExternal(url); });
      return { action: 'deny' };
    });
    const blockApp = (e, url) => {
      if (!/^https?:|^file:|^about:|^data:|^blob:/.test(url)) {
        e.preventDefault();
        if (win) dialog.showMessageBox(win, { type:'question', buttons:['打开','留在网页'], defaultId:1, message:'这个链接想跳到其他 App，打开吗？' }).then(r => { if (r.response === 0) shell.openExternal(url); });
      }
    };
    contents.on('will-navigate', blockApp);
    contents.on('will-redirect', blockApp);
  }
});
app.whenReady().then(() => {
  // 广告拦截
  session.defaultSession.webRequest.onBeforeRequest((details, cb) => {
    const u = details.url.toLowerCase();
    cb({ cancel: AD_HOSTS.some(h => u.includes(h)) });
  });
  createWindow();
  app.on('activate', () => { if (BrowserWindow.getAllWindows().length === 0) createWindow(); });
});
app.on('window-all-closed', () => { if (process.platform !== 'darwin') app.quit(); });

// 下载媒体到下载文件夹
ipcMain.handle('download-media', async (e, url, referer) => {
  try {
    const name = decodeURIComponent(url.split('/').pop().split('?')[0]) || 'media';
    const dest = path.join(app.getPath('downloads'), /\.(mp4|mov|webm|jpg|jpeg|png|gif|webp)$/i.test(name) ? name : name + '.mp4');
    const res = await fetch(url, { headers: { 'User-Agent': 'Mozilla/5.0', Referer: referer || '' } });
    if (!res.ok) return '下载失败 ' + res.status;
    fs.writeFileSync(dest, Buffer.from(await res.arrayBuffer()));
    return '已保存到下载文件夹：' + path.basename(dest);
  } catch (err) { return '下载失败：' + err.message; }
});
ipcMain.handle('clear-data', async () => {
  await session.defaultSession.clearCache();
  await session.defaultSession.clearStorageData();
  return '缓存和 Cookie 已清除';
});
