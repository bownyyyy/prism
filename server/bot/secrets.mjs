import {readFileSync} from 'node:fs'

export function secret(name) {
  const file=process.env[name+'_FILE']
  return file?readFileSync(file,'utf8').trim():process.env[name]
}
