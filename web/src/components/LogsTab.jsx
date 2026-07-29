import React, { useEffect, useState, useCallback } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'

const OUTCOME = {
  success: { label: 'Успіх', cls: 't1' }, failed: { label: 'Провал', cls: 't3' },
  timeout: { label: 'Таймаут', cls: 't3' }, aborted: { label: 'Стоп', cls: 't2' },
  cancelled: { label: 'Скасовано', cls: 't2' },
}
const fmtTime = (ts) => ts ? new Date(ts * 1000).toLocaleString('uk-UA', { hour12: false }) : '—'

export default function LogsTab() {
  const [rows, setRows] = useState([])
  const [outcome, setOutcome] = useState('')
  const [kind, setKind] = useState('')
  const [expanded, setExpanded] = useState(null)
  const [rewards, setRewards] = useState([])

  const load = useCallback(async () => {
    if (isBrowser) { setRows([]); return }
    const r = await sendToLua('admin:runsHistory', { outcome, kind })
    setRows(Array.isArray(r) ? r : [])
  }, [outcome, kind])
  useEffect(() => { load() }, [load])

  const toggle = async (id) => {
    if (expanded === id) { setExpanded(null); return }
    setExpanded(id)
    if (!isBrowser) {
      const rw = await sendToLua('admin:runRewards', id)
      setRewards(Array.isArray(rw) ? rw : [])
    }
  }

  return (
    <div>
      <div className="gm-toolbar">
        <span style={{ fontSize: 12, color: 'var(--muted)' }}>Результат:</span>
        <select className="gm-select" value={outcome} onChange={(e) => setOutcome(e.target.value)}>
          <option value="">усі</option>
          <option value="success">успіх</option>
          <option value="failed">провал</option>
          <option value="timeout">таймаут</option>
          <option value="aborted">стоп</option>
        </select>
        <span style={{ fontSize: 12, color: 'var(--muted)' }}>Тип:</span>
        <select className="gm-select" value={kind} onChange={(e) => setKind(e.target.value)}>
          <option value="">усі</option>
          <option value="faction">фракційні</option>
          <option value="world">події</option>
        </select>
        <div style={{ flex: 1 }} />
        <button className="gm-btn ghost" onClick={load}>↻ Оновити</button>
      </div>

      {rows.length === 0 ? (
        <div className="gm-empty">Історія порожня.</div>
      ) : (
        <table className="gm-table">
          <thead>
            <tr>
              <th style={{ width: 50 }}>#</th><th>Місія</th><th style={{ width: 100 }}>Результат</th>
              <th style={{ width: 120 }}>Кому</th><th style={{ width: 90 }}>Виплата</th>
              <th style={{ width: 160 }}>Завершено</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => {
              const o = OUTCOME[r.state] || { label: r.state, cls: 't2' }
              return (
                <React.Fragment key={r.id}>
                  <tr onClick={() => toggle(r.id)} style={{ cursor: 'pointer' }}>
                    <td style={{ color: 'var(--muted)' }}>{r.id}</td>
                    <td>{r.preset_key} {r.is_test ? <span style={{ color: 'var(--warn)', fontSize: 11 }}>ТЕСТ</span> : null}
                      <span style={{ color: 'var(--muted)', fontSize: 11 }}> · {r.preset_kind === 'world' ? 'подія' : 'фракційна'}</span>
                    </td>
                    <td><span className={`badge ${o.cls}`}>{o.label}</span></td>
                    <td style={{ color: 'var(--muted)', fontSize: 12 }}>{r.outcome_actor || '—'}</td>
                    <td style={{ fontVariantNumeric: 'tabular-nums' }}>{(r.reward_paid || 0).toLocaleString()}</td>
                    <td style={{ color: 'var(--muted)', fontSize: 12 }}>{fmtTime(r.ended_at)}</td>
                  </tr>
                  {expanded === r.id && (
                    <tr>
                      <td colSpan={6} style={{ background: 'var(--panel)' }}>
                        {rewards.length === 0 ? (
                          <div style={{ color: 'var(--muted)', fontSize: 12, padding: 8 }}>Виплат не зафіксовано.</div>
                        ) : (
                          <div style={{ padding: 8, display: 'flex', flexDirection: 'column', gap: 4 }}>
                            {rewards.map((w, i) => (
                              <div key={i} style={{ fontSize: 12, display: 'flex', gap: 10 }}>
                                <span style={{ width: 60, color: 'var(--muted)' }}>{w.channel}</span>
                                <span style={{ width: 120 }}>{w.actor_key || w.identifier || '—'}</span>
                                <span style={{ width: 80, color: w.ok ? 'var(--ok)' : 'var(--danger)' }}>{w.amount}</span>
                                <span style={{ color: 'var(--muted)' }}>{w.reason}</span>
                              </div>
                            ))}
                          </div>
                        )}
                      </td>
                    </tr>
                  )}
                </React.Fragment>
              )
            })}
          </tbody>
        </table>
      )}
    </div>
  )
}
