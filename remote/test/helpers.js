'use strict';

/*
 * Cliente de pruebas que habla IBRP igual que la app iOS.
 * Sirve para validar el servidor sin iPad.
 */

const net = require('node:net');
const fs = require('node:fs');

const FRAME_JSON = 1;
const FRAME_JPEG = 2;

function encodeJSON(obj) {
  const body = Buffer.from(JSON.stringify(obj), 'utf8');
  const out = Buffer.allocUnsafe(5 + body.length);
  out.writeUInt32BE(body.length + 1, 0);
  out.writeUInt8(FRAME_JSON, 4);
  body.copy(out, 5);
  return out;
}

class TestClient {
  constructor(options) {
    const opts = options || {};
    this.port = opts.port || 8099;
    this.host = opts.host || '127.0.0.1';
    this.width = opts.width || 768;
    this.height = opts.height || 920;
    this.socket = null;
    this.buffer = Buffer.alloc(0);
    this.messages = [];
    this.waiters = [];
    this.frameCounts = new Map();
    this.lastFrame = new Map();
    this.frameWaiters = [];
    this.closed = false;
    this.reqSeq = 0;
    this.keepFrames = !!opts.keepFrames;
    this.frameLog = [];
  }

  connect() {
    return new Promise((resolve, reject) => {
      const socket = net.createConnection({ port: this.port, host: this.host }, () => {
        this.send({ t: 'hello', deviceId: 'test-client', width: this.width, height: this.height });
      });
      this.socket = socket;
      socket.setNoDelay(true);
      socket.on('data', (chunk) => this.onData(chunk));
      socket.on('error', (error) => { if (!this.helloDone) { reject(error); } });
      socket.on('close', () => { this.closed = true; this.flushWaiters(); });
      this.waitFor((m) => m.t === 'welcome', 20000).then((msg) => {
        this.helloDone = true;
        this.welcome = msg;
        resolve(msg);
      }).catch((error) => { this.helloDone = true; reject(error); });
    });
  }

  close() {
    if (this.socket) { this.socket.destroy(); }
  }

  send(obj) {
    if (!this.socket || this.socket.destroyed) { return; }
    this.socket.write(encodeJSON(obj));
  }

  nextReqId() { this.reqSeq += 1; return 'r' + this.reqSeq; }

  open(url) {
    const reqId = this.nextReqId();
    this.send({ t: 'open', reqId, url: url || '' });
    return this.waitFor((m) => m.t === 'opened' && m.reqId === reqId, 30000).then((m) => m.tabId);
  }

  selectTab(tabId) { this.send({ t: 'selectTab', tabId }); }
  navigate(tabId, url) { this.send({ t: 'navigate', tabId, url }); }
  back(tabId) { this.send({ t: 'back', tabId }); }
  forward(tabId) { this.send({ t: 'forward', tabId }); }
  reload(tabId) { this.send({ t: 'reload', tabId }); }
  stop(tabId) { this.send({ t: 'stop', tabId }); }
  closeTab(tabId) { this.send({ t: 'closeTab', tabId }); }
  resize(width, height) { this.width = width; this.height = height; this.send({ t: 'resize', width, height }); }
  tap(tabId, x, y) { this.send({ t: 'tap', tabId, x, y }); }
  scroll(tabId, x, y, dx, dy) { this.send({ t: 'scroll', tabId, x, y, dx, dy }); }
  text(tabId, value) { this.send({ t: 'text', tabId, value }); }
  key(tabId, key) { this.send({ t: 'key', tabId, key }); }
  blur(tabId) { this.send({ t: 'blur', tabId }); }

  onData(chunk) {
    this.buffer = this.buffer.length ? Buffer.concat([this.buffer, chunk]) : chunk;
    while (this.buffer.length >= 5) {
      const length = this.buffer.readUInt32BE(0);
      const type = this.buffer.readUInt8(4);
      if (this.buffer.length < 4 + length) { break; }
      const payload = this.buffer.subarray(5, 4 + length);
      this.buffer = this.buffer.subarray(4 + length);
      if (type === FRAME_JSON) {
        let msg;
        try { msg = JSON.parse(payload.toString('utf8')); } catch (e) { continue; }
        this.messages.push(msg);
        this.flushWaiters();
      } else if (type === FRAME_JPEG && payload.length > 4) {
        const metaLen = payload.readUInt32BE(0);
        let meta = {};
        try { meta = JSON.parse(payload.subarray(4, 4 + metaLen).toString('utf8')); } catch (e) {}
        const jpeg = Buffer.from(payload.subarray(4 + metaLen));
        const tabId = meta.tabId;
        this.frameCounts.set(tabId, (this.frameCounts.get(tabId) || 0) + 1);
        this.lastFrame.set(tabId, { meta, jpeg, at: Date.now() });
        if (this.keepFrames) { this.frameLog.push({ meta, jpeg, at: Date.now() }); }
        this.flushFrameWaiters();
      }
    }
  }

  frameCount(tabId) { return this.frameCounts.get(tabId) || 0; }

  lastFrameFor(tabId) { return this.lastFrame.get(tabId) || null; }

  saveFrame(tabId, file) {
    const frame = this.lastFrame.get(tabId);
    if (!frame) { throw new Error('No hay fotograma para ' + tabId); }
    fs.writeFileSync(file, frame.jpeg);
    return file;
  }

  waitFor(predicate, timeoutMs, fromIndex) {
    const start = fromIndex == null ? 0 : fromIndex;
    for (let i = start; i < this.messages.length; i += 1) {
      if (predicate(this.messages[i])) { return Promise.resolve(this.messages[i]); }
    }
    return new Promise((resolve, reject) => {
      const waiter = { predicate, resolve, reject, fromIndex: this.messages.length };
      waiter.timer = setTimeout(() => {
        this.waiters = this.waiters.filter((w) => w !== waiter);
        reject(new Error('Timeout esperando mensaje (' + timeoutMs + ' ms)'));
      }, timeoutMs || 15000);
      this.waiters.push(waiter);
    });
  }

  waitForState(tabId, predicate, timeoutMs) {
    const check = (m) => m.t === 'state' && m.tabId === tabId && (!predicate || predicate(m));
    return this.waitFor(check, timeoutMs);
  }

  waitForFrame(tabId, afterCount, timeoutMs) {
    const current = this.frameCount(tabId) || 0;
    const threshold = afterCount == null ? current + 1 : afterCount;
    if ((this.frameCounts.get(tabId) || 0) >= threshold) {
      return Promise.resolve(this.lastFrame.get(tabId));
    }
    return new Promise((resolve, reject) => {
      const waiter = { tabId, threshold, resolve, reject };
      waiter.timer = setTimeout(() => {
        this.frameWaiters = this.frameWaiters.filter((w) => w !== waiter);
        reject(new Error('Timeout esperando fotograma de ' + tabId));
      }, timeoutMs || 15000);
      this.frameWaiters.push(waiter);
    });
  }

  flushWaiters() {
    const pending = this.waiters.slice();
    for (const waiter of pending) {
      for (let i = waiter.fromIndex; i < this.messages.length; i += 1) {
        if (waiter.predicate(this.messages[i])) {
          clearTimeout(waiter.timer);
          this.waiters = this.waiters.filter((w) => w !== waiter);
          waiter.resolve(this.messages[i]);
          break;
        }
      }
    }
  }

  flushFrameWaiters() {
    const pending = this.frameWaiters.slice();
    for (const waiter of pending) {
      const count = this.frameCounts.get(waiter.tabId) || 0;
      if (count >= waiter.threshold) {
        clearTimeout(waiter.timer);
        this.frameWaiters = this.frameWaiters.filter((w) => w !== waiter);
        waiter.resolve(this.lastFrame.get(waiter.tabId));
      }
    }
  }
}

function sleep(ms) { return new Promise((resolve) => setTimeout(resolve, ms)); }

module.exports = { TestClient, sleep };
