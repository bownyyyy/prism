import {parentPort} from 'node:worker_threads'
import {compute} from './gateway.mjs'

// The worker receives the isolated function and its bounded JSON argument.
// No workspace, credentials or model session are transferred.
parentPort.on('message',({code,input})=>{
  try{parentPort.postMessage({value:compute({code},input)})}
  catch(e){parentPort.postMessage({error:e.code==='invalid'?'invalid':'extension'})}
})
