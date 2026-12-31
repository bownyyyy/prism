// A real loopback service, with deterministic tool calls instead of a model.
// Each test gets a new in-memory store and a fresh process without credentials.
import { randomUUID } from 'node:crypto'
import { createInterface } from 'node:readline'
import { start } from '../../../server/core/service.mjs'

const form = {
  fields: [
    { id: 'when', kind: 'single', label: '时间', options: ['am', 'pm'] },
    { id: 'days', kind: 'multi', label: '日期', options: ['mo', 'we'] },
    { id: 'online', kind: 'toggle', label: '线上' },
    { id: 'note', kind: 'text', label: '说明' },
  ],
}
const slot = { title: '运动', start: '2099-03-09T00:00:00Z', end: '2099-03-09T01:00:00Z' }
const state = {}
const undoRoutes = ['command.adopt', 'commit_schedule', 'prism:decision']
let scenario, plan
let turn = 0
const runner = {
  enabled: true, health: async () => true, forget: async () => {},
  async turn({ text, onTool }) {
    const payload = JSON.parse(text)
    const tool = (name, args = {}) => onTool({ name, args, callId: randomUUID() })
    const wait = async (question, schema, confirmArtifactId) => {
      await tool('request_wait', {
        question, ...(schema && { form: schema }), ...(confirmArtifactId && { confirmArtifactId }),
      })
      return { text: 'NO_REPLY' }
    }
    turn++
    if (payload.wait?.answers) {
      state.received = payload.wait.answers
      if (scenario === 'selection' || scenario === 'confirm') {
        state.direct = await tool('commit_schedule')
        state.gateway = await tool('invoke', { id: 'prism:decision', version: 1, args: {} })
      }
      return { text: '收到' }
    }
    if (turn === 2 && scenario === 'later') return wait('写在哪本笔记里？')
    if (turn === 2 && ['combined', 'other'].includes(scenario)) return wait('Which notebook?')
    if (payload.input?.text === 'reschedule') {
      const { id, v } = await tool('read_evidence', { id: 'movable' })
      state.replan = await tool('propose_schedule', { slots: [{ ...slot, id, v }], refs: [{ id, v }] })
      return { text: '已重新试排' }
    }
    if (turn === 2 && ['commit_schedule', 'prism:decision'].includes(scenario)) {
      const args = { artifactId: plan.id, expectedVersion: plan.v }
      const decision = scenario === 'commit_schedule'
        ? await tool(scenario, args)
        : await tool('invoke', { id: scenario, version: 1, args })
      state.outcome = decision.status ?? decision.error
      return { text: '已采纳' }
    }
    if (turn > 1) return { text: '收到' }
    scenario = payload.input.text
    state.zone = payload.zone
    state.dayZone = (await tool('get_day_context', { date: '2099-03-09' })).zone
    if (scenario === 'form') return wait('如何安排？', form)
    if (scenario === 'selection' || scenario === 'confirm') {
      if (scenario === 'confirm') await tool('propose_schedule', { slots: [slot] })
      const label = scenario === 'selection' ? '明天下午三点开会' : '确认采纳'
      return wait('选择一个时段', {
        fields: [{
          id: 'slot', kind: 'single', label: '安排', default: 'pm',
          options: [{ value: 'pm', label }],
        }],
      })
    }
    const mixed = scenario === 'mixed' || scenario === 'other' || undoRoutes.includes(scenario)
    if (mixed || scenario === 'move' || scenario === 'combined') {
      const prior = { id: 'movable', v: 1 }
      await tool('read_evidence', { id: prior.id })
      const slots = [{ ...slot, ...prior }]
      if (mixed) {
        slots.push({ title: '整理', start: '2099-03-09T02:00:00Z', end: '2099-03-09T02:30:00Z' })
      }
      plan = await tool('propose_schedule', { slots, refs: [prior] })
    } else {
      plan = await tool('propose_schedule', { slots: [slot] })
    }
    if (scenario === 'revision' || scenario === 'other') return { text: '请查看草案' }
    if (scenario === 'independent') {
      return wait('Which notebook?', { fields: [{ id: 'notebook', label: 'Notebook', kind: 'text' }] })
    }
    if (!plan.id) throw new Error('Missing proposed artifact id')
    return wait('采纳这份日程吗？', undefined, plan.id)
  },
}
const service = await start({
  sqlite: ':memory:', host: '127.0.0.1', port: 0, runner, voiceSecret: () => undefined,
  runtimeOptions: { lookDelay: 86400000, intervalMs: 60000, backgroundMs: 86400000, tidy: false },
})
const reply = value => process.stdout.write(JSON.stringify(value) + '\n')
reply({ origin: service.origin, code: (await service.invite()).code })
const input = createInterface({ input: process.stdin, crlfDelay: Infinity })
try {
  for await (const command of input) {
    if (command === 'close') break
    await service.runtime.tick()
    await service.runtime.idle()
    if (command === 'revise') {
      await service.db.tx(t => {
        const p = t.list('artifact').find(a => a.data.status === 'draft')
        t.put('artifact', { ...p.data, title: '新版草案' }, p.id, { author: 'bot', expected: p.v })
      })
    }
    reply(await service.db.tx(t => ({
      ...state, messageZone: t.get('input')?.data.zone, recordZone: t.get('note')?.data.zone,
      actions: t.list('action').length, plans: t.list('artifact').map(a => a.data.status),
      movable: t.get('movable')?.data, originalPlan: plan?.id && t.get(plan.id),
      waits: t.list('work').filter(w => w.data.status === 'waiting').map(w => w.data.question),
      replies: t.list('message').filter(m => m.data.mode === 'reply').length,
    })))
  }
} finally {
  input.close()
  await service.close()
}
