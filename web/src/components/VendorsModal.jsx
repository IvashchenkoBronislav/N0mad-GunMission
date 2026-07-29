import React, { useEffect, useState } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'

// Керування NPC-замовниками. «Додати тут» ставить педа на позиції адміна,
// прив'язаного або до конкретної місії, або до будь-якої npc-місії.
export default function VendorsModal({ presets, onClose }) {
  const [vendors, setVendors] = useState([])
  const [presetId, setPresetId] = useState('')   // '' = будь-яка npc-місія
  const [model, setModel] = useState('s_m_y_dealer_01')

  const load = async () => {
    if (isBrowser) { setVendors([]); return }
    const list = await sendToLua('admin:vendorList')
    setVendors(Array.isArray(list) ? list : [])
  }
  useEffect(() => { load() }, [])

  const addHere = async () => {
    if (isBrowser) return
    const res = await sendToLua('admin:vendorAdd', { model, presetId: presetId ? +presetId : null })
    if (res?.vendors) setVendors(res.vendors)
  }
  const remove = async (id) => {
    if (isBrowser) return
    const res = await sendToLua('admin:vendorRemove', id)
    if (res?.vendors) setVendors(res.vendors)
  }

  const nameOf = (pid) => presets.find((p) => p.id === pid)?.name || 'будь-яка npc-місія'

  return (
    <div className="gm-overlay" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="gm-modal" style={{ width: 560 }}>
        <div className="gm-modal-head">NPC-замовники на карті</div>
        <div className="gm-modal-body">
          <div className="gm-row-2">
            <div className="gm-field">
              <label>Прив'язати до місії</label>
              <select className="gm-select" value={presetId} onChange={(e) => setPresetId(e.target.value)}>
                <option value="">Будь-яка npc-місія</option>
                {presets.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
              </select>
            </div>
            <div className="gm-field">
              <label>Модель педа</label>
              <input className="gm-input" value={model} onChange={(e) => setModel(e.target.value)} />
            </div>
          </div>

          {vendors.length === 0 ? (
            <div style={{ color: 'var(--muted)', textAlign: 'center', padding: 16 }}>Ще немає замовників</div>
          ) : (
            <table className="gm-table">
              <thead><tr><th>Місія</th><th>Модель</th><th style={{ width: 60 }}></th></tr></thead>
              <tbody>
                {vendors.map((v) => (
                  <tr key={v.id}>
                    <td>{nameOf(v.preset_id)}</td>
                    <td style={{ color: 'var(--muted)', fontSize: 12 }}>{v.model}</td>
                    <td><button className="gm-btn sm danger" onClick={() => remove(v.id)}>✕</button></td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </div>
        <div className="gm-modal-foot">
          <button className="gm-btn" onClick={addHere}>➕ Додати тут</button>
          <button className="gm-btn ghost" onClick={onClose}>Закрити</button>
        </div>
      </div>
    </div>
  )
}
