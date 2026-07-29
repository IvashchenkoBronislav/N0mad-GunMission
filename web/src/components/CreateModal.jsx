import React, { useState } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'

export default function CreateModal({ data, onClose, onCreated }) {
  const [name, setName] = useState('')
  const [kind, setKind] = useState('faction')
  const [tier, setTier] = useState('T2')
  const [side, setSide] = useState('crime')
  const [archetype, setArchetype] = useState('sweep')
  const [busy, setBusy] = useState(false)

  const create = async () => {
    if (!name.trim() || busy) return
    setBusy(true)
    if (!isBrowser) {
      await sendToLua('admin:createPreset', { name, preset_kind: kind, tier, side, archetype })
    }
    onCreated()
  }

  return (
    <div className="gm-overlay" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="gm-modal">
        <div className="gm-modal-head">Нова місія</div>
        <div className="gm-modal-body">
          <div className="gm-field">
            <label>Назва (для гравця)</label>
            <input className="gm-input" autoFocus value={name}
                   onChange={(e) => setName(e.target.value)} placeholder="Склад на Мірор Парк" />
          </div>
          <div className="gm-row-2">
            <div className="gm-field">
              <label>Тип контенту</label>
              <select className="gm-select" value={kind} onChange={(e) => setKind(e.target.value)}>
                <option value="faction">Фракційна місія</option>
                <option value="world">Світова подія</option>
              </select>
            </div>
            <div className="gm-field">
              <label>Архетип (шаблон)</label>
              <select className="gm-select" value={archetype} onChange={(e) => setArchetype(e.target.value)}>
                {(data.archetypes || []).map((a) => <option key={a} value={a}>{a}</option>)}
              </select>
            </div>
          </div>
          <div className="gm-row-2">
            <div className="gm-field">
              <label>Тір</label>
              <select className="gm-select" value={tier} onChange={(e) => setTier(e.target.value)}>
                {(data.tiers || ['T1', 'T2', 'T3']).map((t) => <option key={t} value={t}>{t}</option>)}
              </select>
            </div>
            <div className="gm-field">
              <label>Сторона</label>
              <select className="gm-select" value={side} onChange={(e) => setSide(e.target.value)}>
                <option value="crime">Крайм (Сімʼя)</option>
                <option value="state">Держ (Корпорація)</option>
                <option value="any">Будь-яка</option>
              </select>
            </div>
          </div>
        </div>
        <div className="gm-modal-foot">
          <button className="gm-btn ghost" onClick={onClose}>Скасувати</button>
          <button className="gm-btn primary" onClick={create} disabled={!name.trim() || busy}>
            Створити й відкрити редактор
          </button>
        </div>
      </div>
    </div>
  )
}
