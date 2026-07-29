import React, { useEffect, useState } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'

// Пул точок спавну пресета. Той самий пресет спавниться на будь-якій точці
// (розкладка в локальних координатах). Для world-подій точку обирає планувальник.
export default function LocationsModal({ preset, onClose }) {
  const [locs, setLocs] = useState([])
  const [busy, setBusy] = useState(false)

  const load = async () => {
    if (isBrowser) { setLocs([]); return }
    const list = await sendToLua('admin:listLocations', preset.id)
    setLocs(Array.isArray(list) ? list : [])
  }
  useEffect(() => { load() }, [])

  const addHere = async () => {
    if (isBrowser || busy) return
    setBusy(true)
    const res = await sendToLua('admin:addLocation', { presetId: preset.id })
    if (res?.locations) setLocs(res.locations)
    setBusy(false)
  }

  const remove = async (locId) => {
    if (isBrowser) return
    const res = await sendToLua('admin:removeLocation', { presetId: preset.id, locId })
    if (res?.locations) setLocs(res.locations)
  }

  const testAt = (locId) => !isBrowser && sendToLua('admin:testAtLocation', { presetId: preset.id, locId }).then((r) => {
    if (r?.ok) sendToLua('gm:close')
  })
  const testRandom = () => !isBrowser && sendToLua('admin:testAtLocation', { presetId: preset.id }).then((r) => {
    if (r?.ok) sendToLua('gm:close')
  })

  return (
    <div className="gm-overlay" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="gm-modal" style={{ width: 560 }}>
        <div className="gm-modal-head">Точки спавну — {preset.name}</div>
        <div className="gm-modal-body">
          <div style={{ fontSize: 12, color: 'var(--muted)', lineHeight: 1.5 }}>
            Той самий пресет спавниться на будь-якій точці пулу (розкладка в локальних
            координатах). Для світових подій точку обирає планувальник випадково за вагою.
            Приїдьте на місце й натисніть «Додати тут».
          </div>

          {locs.length === 0 ? (
            <div style={{ color: 'var(--muted)', textAlign: 'center', padding: 20 }}>
              Ще немає жодної точки. Тест піде з поточної позиції адміна.
            </div>
          ) : (
            <table className="gm-table">
              <thead><tr><th>Точка</th><th>Координати</th><th style={{ width: 140 }}></th></tr></thead>
              <tbody>
                {locs.map((l) => (
                  <tr key={l.id}>
                    <td>{l.label}</td>
                    <td style={{ color: 'var(--muted)', fontSize: 12 }}>
                      {l.x.toFixed(0)}, {l.y.toFixed(0)}, {l.z.toFixed(0)}
                    </td>
                    <td>
                      <div className="row-actions">
                        <button className="gm-btn sm" onClick={() => testAt(l.id)}>▶ Тест тут</button>
                        <button className="gm-btn sm danger" onClick={() => remove(l.id)}>✕</button>
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </div>
        <div className="gm-modal-foot">
          <button className="gm-btn" onClick={addHere} disabled={busy}>➕ Додати тут</button>
          {locs.length > 0 && <button className="gm-btn ghost" onClick={testRandom}>🎲 Тест на випадковій</button>}
          <button className="gm-btn ghost" onClick={onClose}>Закрити</button>
        </div>
      </div>
    </div>
  )
}
