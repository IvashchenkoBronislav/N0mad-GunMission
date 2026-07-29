import React, { useEffect, useState } from 'react'
import { onNuiMessage } from '../utils/nui'

// Оверлей-трекер активної місії. Завжди змонтований, pointer-events:none,
// не забирає фокус. Живиться подіями gm:run:state / gm:run:end від client/run.lua.
export default function RunHud() {
  const [run, setRun] = useState(null)
  const [ended, setEnded] = useState(null)

  useEffect(() => {
    const offs = [
      onNuiMessage('gm:run:state', ({ data }) => { setRun(data); setEnded(null) }),
      onNuiMessage('gm:run:end', ({ outcome }) => {
        setRun(null)
        setEnded(outcome)
        setTimeout(() => setEnded(null), 4000)
      }),
    ]
    return () => offs.forEach((off) => off())
  }, [])

  if (ended) {
    const ok = ended === 'success'
    return (
      <div className="gm-hud">
        <div className={`gm-hud-result ${ok ? 'ok' : 'fail'}`}>
          {ok ? 'Місію виконано' : 'Місію провалено'}
        </div>
      </div>
    )
  }

  if (!run || !run.progress) return null
  const { label, have, need } = run.progress
  const pct = need > 0 ? Math.min(100, Math.round((have / need) * 100)) : 0

  return (
    <div className="gm-hud">
      <div className="gm-hud-card">
        <div className="gm-hud-title">{label || 'Завдання'}</div>
        <div className="gm-hud-obj">
          <span>{run.progress.text || objectiveText(run.progress)}</span>
          <span className="gm-hud-count">{have}/{need}</span>
        </div>
        {need > 0 && (
          <div className="gm-hud-bar"><div className="gm-hud-bar-fill" style={{ width: `${pct}%` }} /></div>
        )}
      </div>
    </div>
  )
}

function objectiveText(p) {
  if (!p.need) return 'У процесі…'
  return p.have >= p.need ? 'Готово' : 'Ліквідувати ворогів'
}
