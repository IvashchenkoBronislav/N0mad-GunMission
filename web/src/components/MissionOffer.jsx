import React, { useEffect, useState } from 'react'
import { onNuiMessage, sendToLua } from '../utils/nui'

// Панель пропозицій NPC-замовника. Завжди змонтована; відкривається подією
// gm:offer:open від client/vendors.lua (з фокусом). Гравець бере місію.
export default function MissionOffer() {
  const [offer, setOffer] = useState(null)   // { vendorId, missions[] }
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    const off = onNuiMessage('gm:offer:open', ({ data }) => setOffer(data))
    return off
  }, [])

  const close = () => { setOffer(null); sendToLua('gm:offer:close') }

  const take = async (m) => {
    if (busy) return
    setBusy(true)
    const res = await sendToLua('gm:offer:take', { presetId: m.presetId })
    setBusy(false)
    setOffer(null)
    // нотифікації про помилку показує сервер
  }

  if (!offer) return null

  const fmtCd = (s) => s > 0 ? `${Math.ceil(s / 60)} хв` : null

  return (
    <div className="gm-overlay" onMouseDown={(e) => e.target === e.currentTarget && close()}>
      <div className="gm-modal" style={{ width: 520 }}>
        <div className="gm-modal-head">Доступні завдання</div>
        <div className="gm-modal-body" style={{ maxHeight: 460, overflow: 'auto' }}>
          {offer.missions.length === 0 ? (
            <div style={{ color: 'var(--muted)', textAlign: 'center', padding: 20 }}>Немає завдань</div>
          ) : offer.missions.map((m) => {
            const cd = fmtCd(m.cooldown)
            return (
              <div key={m.presetId} className="gm-offer-card">
                <div style={{ flex: 1 }}>
                  <div style={{ fontWeight: 600 }}>{m.name}</div>
                  <div style={{ fontSize: 12, color: 'var(--muted)' }}>
                    <span className={`badge ${m.tier?.toLowerCase()}`}>{m.tier}</span>
                    {m.reward > 0 && <span style={{ marginLeft: 8 }}>Винагорода ~{m.reward.toLocaleString()}</span>}
                  </div>
                </div>
                {cd
                  ? <span style={{ fontSize: 12, color: 'var(--warn)' }}>Кулдаун: {cd}</span>
                  : <button className="gm-btn primary" disabled={busy} onClick={() => take(m)}>Взяти</button>}
              </div>
            )
          })}
        </div>
        <div className="gm-modal-foot">
          <button className="gm-btn ghost" onClick={close}>Закрити</button>
        </div>
      </div>
    </div>
  )
}
