'use strict';

const fs = require('fs');
const http = require('http');
const path = require('path');
const { PicGo } = require('picgo');

const token = process.env.NEXUS_PICGO_WORKER_TOKEN;
if (!token) process.exit(64);

const send = (response, status, body) => {
  response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
  response.end(JSON.stringify(body));
};

const readJSON = request => new Promise((resolve, reject) => {
  const chunks = [];
  let size = 0;
  request.on('data', chunk => {
    size += chunk.length;
    if (size > 16 * 1024) {
      reject(new Error('request too large'));
      request.destroy();
      return;
    }
    chunks.push(chunk);
  });
  request.on('end', () => {
    try {
      resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')));
    } catch (_) {
      reject(new Error('invalid json'));
    }
  });
  request.on('error', reject);
});

const isRegularFile = value => {
  try {
    return path.isAbsolute(value) && fs.statSync(value).isFile();
  } catch (_) {
    return false;
  }
};

let queue = Promise.resolve();
const server = http.createServer(async (request, response) => {
  if (request.method !== 'POST' || request.url !== '/upload') {
    send(response, 404, { success: false });
    return;
  }
  if (request.headers['x-nexus-picgo-token'] !== token) {
    send(response, 401, { success: false });
    return;
  }
  try {
    const body = await readJSON(request);
    if (!body || !isRegularFile(body.imagePath) || !isRegularFile(body.configurationPath)) {
      send(response, 400, { success: false });
      return;
    }
    const execute = async () => {
      const picgo = new PicGo(body.configurationPath);
      const result = await picgo.upload([body.imagePath]);
      const urls = result.map(item => item && item.imgUrl).filter(value => typeof value === 'string' && value.length > 0);
      if (urls.length !== 1) throw new Error('invalid upload response');
      return urls[0];
    };
    const current = queue.then(execute, execute);
    queue = current.catch(() => undefined);
    const url = await current;
    send(response, 200, { success: true, url });
  } catch (_) {
    send(response, 502, { success: false });
  }
});

server.listen(0, '127.0.0.1', () => {
  const address = server.address();
  process.stdout.write(`${JSON.stringify({ port: address.port })}\n`);
  console.log = () => {};
  console.warn = () => {};
  console.error = () => {};
});

const stop = () => server.close(() => process.exit(0));
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
