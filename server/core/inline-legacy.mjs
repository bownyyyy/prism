// Offline compatibility conversion for the previous core. The ordinary
// database lock prevents this running beside any core, including an old one.
import {openStorage} from './storage.mjs'
if(process.argv[2]!=='--restore-inline')throw Error('请确认旧版回退操作')
const driver=await openStorage({},true)
await driver.close()
console.log('Restored inline revisions for legacy core')
