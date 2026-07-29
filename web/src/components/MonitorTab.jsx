import React, { useEffect, useState, useCallback } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'

// Монітор активних місій у реальному часі. Автооновлення кожні 3 с.
const STATE_LABEL = {
  queued: 'черга', arming: 'підготовка', active: 'активна', dormant: 'нема гравців',
  resolving: 'завершується',
}

export default function MonitorTab() {
  const [runs, setRuns] = useState([])

  const refresh = useCallback(async () => {
    if (isBrowser) {
      setRuns([{ runId: 'r1', name: 'Склад на Мірор Парк', kind: 'faction', tier: 'T2', state: 'active', stage: 0, wave: 2, maxWave: 5, aliveNpc: 6, totalNpc: 12, participants: 4, cops: 1, isTest: false }])
      return
    }
    const list = await sendToLua('admin:runs')
    setRuns(Array.isArray(list) ? list : [])
  }, [])

  useEffect(() => {
    refresh()
    const t = setInterval(refresh, 3000)
    return () => clearInterval(t)
  }, [refresh])

  const action = async (runId, act) => {
    if (isBrowser) return
    const res = await sendToLua('admin:runAction', { runId, action: act })
    if (act === 'tp' && res?.coords) sendToLua('gm:teleport', res.coords)
    else refresh()
  }

  return (
    <div>
      <div className="gm-toolbar">
        <div style={{ flex: 1, fontWeight: 600 }}>Активні місії: {runs.length}</div>
        <button className="gm-btn ghost" onClick={refresh}>↻ Оновити</button>
      </div>

      {runs.length === 0 ? (
        <div className="gm-empty">Зараз немає активних місій.</div>
      ) : (
        <table className="gm-table">
          <thead>
            <tr>
              <th>Місія</th><th style={{ width: 60 }}>Тір</th><th style={{ width: 110 }}>Стан</th>
              <th style={{ width: 90 }}>Вороги</th><th style={{ width: 80 }}>Хвиля</th>
              <th style={{ width: 110 }}>Гравці</th><th style={{ width: 260 }}></th>
            </tr>
          </thead>
          <tbody>
            {runs.map((r) => (
              <tr key={r.runId}>
                <td>
                  <div style={{ fontWeight: 600 }}>{r.name} {r.isTest && <span style={{ color: 'var(--warn)', fontSize: 11 }}>ТЕСТ</span>}</div>
                  <div style={{ color: 'var(--muted)', fontSize: 11 }}>{r.kind === 'world' ? 'подія' : 'фракційна'}</div>
                </td>
                <td>{r.tier && <span className={`badge ${r.tier.toLowerCase()}`}>{r.tier}</span>}</td>
                <td><span style={{ color: r.state === 'dormant' ? 'var(--warn)' : 'var(--text)' }}>{STATE_LABEL[r.state] || r.state}</span></td>
                <td style={{ fontVariantNumeric: 'tabular-nums' }}>{r.aliveNpc}/{r.totalNpc}</td>
                <td>{r.maxWave > 0 ? `${r.wave}/${r.maxWave}` : '—'}</td>
                <td>
                  {r.participants} {r.cops > 0 && <span style={{ color: 'var(--accent-state)', fontSize: 11 }}>· 👮{r.cops}</span>}
                </td>
                <td>
                  <div className="row-actions">
                    <button className="gm-btn sm" onClick={() => action(r.runId, 'tp')}>Телепорт</button>
                    <button className="gm-btn sm ghost" onClick={() => action(r.runId, 'success')}>Успіх</button>
                    <button className="gm-btn sm ghost" onClick={() => action(r.runId, 'fail')}>Провал</button>
                    <button className="gm-btn sm danger" onClick={() => action(r.runId, 'abort')}>Стоп</button>
                  </div>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  )
}
