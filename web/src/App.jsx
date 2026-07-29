import React, { useEffect, useState } from 'react'
import { onNuiMessage, sendToLua, isBrowser } from './utils/nui'
import MissionsTab from './components/MissionsTab'
import EditorTab from './components/EditorTab'
import SettingsTab from './components/SettingsTab'
import LaunchTab from './components/LaunchTab'
import MonitorTab from './components/MonitorTab'
import LogsTab from './components/LogsTab'
import RunHud from './components/RunHud'
import MissionOffer from './components/MissionOffer'

const TABS = [
  { id: 'missions', label: 'Місії' },
  { id: 'editor', label: 'Редактор' },
  { id: 'launch', label: 'Запуск' },
  { id: 'balance', label: 'Баланс' },
  { id: 'factions', label: 'Фракції' },
  { id: 'monitor', label: 'Монітор' },
  { id: 'logs', label: 'Логи' },
]

// Мок-дані для браузерного dev-режиму (npm run dev поза грою).
const MOCK = {
  presets: [
    { id: 1, key: 'mirror_stash', name: 'Склад на Мірор Парк', kind: 'faction', tier: 'T1', side: 'crime', archetype: 'sweep', enabled: true, start: { boss: true, npc: false, auto: false } },
    { id: 2, key: 'convoy_paleto', name: 'Конвой Палето', kind: 'world', tier: 'T2', side: 'any', archetype: 'world_convoy', enabled: false, start: { boss: false, npc: false, auto: true } },
  ],
  combat: [
    { id: 'thug', label: "М'ясо" }, { id: 'guard', label: 'Охоронець' },
    { id: 'soldier', label: 'Боєць' }, { id: 'pro', label: 'Професіонал' },
    { id: 'sniper', label: 'Снайпер' }, { id: 'breacher', label: 'Штурмовик' },
    { id: 'boss', label: 'Бос' },
  ],
  tiers: ['T1', 'T2', 'T3'],
  archetypes: ['sweep', 'hold', 'waves', 'retrieval', 'ambush', 'assault', 'escort', 'hit', 'world_convoy', 'world_heli', 'world_airdrop'],
}

export default function App() {
  const [open, setOpen] = useState(isBrowser)
  const [hidden, setHidden] = useState(false)   // сховано на час розстановки в редакторі
  const [tab, setTab] = useState('missions')
  const [data, setData] = useState(isBrowser ? MOCK : { presets: [], combat: [], tiers: [], archetypes: [] })

  useEffect(() => {
    const offs = [
      onNuiMessage('gm:admin:open', ({ data }) => {
        setData(data || {})
        setTab('missions')
        setHidden(false)
        setOpen(true)
      }),
      onNuiMessage('gm:switchTab', ({ tab }) => { setTab(tab); setHidden(false) }),
      onNuiMessage('gm:hide', () => setHidden(true)),
      onNuiMessage('gm:show', () => setHidden(false)),
    ]
    return () => offs.forEach((off) => off())
  }, [])

  const close = () => {
    setOpen(false)
    if (!isBrowser) sendToLua('gm:close')
  }

  useEffect(() => {
    const onKey = (e) => { if (e.key === 'Escape') close() }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [])

  // HUD і панель пропозицій монтуються завжди, незалежно від адмін-панелі.
  if (!open) return <><RunHud /><MissionOffer /></>

  return (
    <>
      <RunHud />
      <MissionOffer />
      <div className="gm-root" style={hidden ? { display: 'none' } : undefined}>
      <div className="gm-admin">
        <div className="gm-header">
          <div className="gm-title">Gun<span>Mission</span></div>
          <div className="gm-tabs">
            {TABS.map((t) => (
              <div key={t.id} className={`gm-tab ${tab === t.id ? 'active' : ''}`} onClick={() => setTab(t.id)}>
                {t.label}
              </div>
            ))}
          </div>
          <div className="gm-close" onClick={close}>✕</div>
        </div>

        <div className="gm-body">
          {tab === 'missions' && <MissionsTab data={data} setData={setData} />}
          {tab === 'editor' && <EditorTab data={data} />}
          {tab === 'balance' && <SettingsTab />}
          {tab === 'launch' && <LaunchTab data={data} />}
          {tab === 'monitor' && <MonitorTab />}
          {tab === 'logs' && <LogsTab />}
          {['factions'].includes(tab) && (
            <Placeholder tab={tab} />
          )}
        </div>
      </div>
      </div>
    </>
  )
}

function Placeholder({ tab }) {
  const notes = {
    launch: 'Налаштування способів запуску (телефон боса / NPC-замовник / автоспавн) — фаза 2.',
    balance: 'Живий калькулятор економіки й per-preset override — фаза 5.',
    factions: 'Матриця «фракція × пресет», кулдауни, стелі — фаза 4.',
    monitor: 'Активні місії в реальному часі — фаза 2-3.',
    logs: 'Історія запусків, множники виплат, авто-флаги — фаза 5.',
  }
  return (
    <div className="placeholder-tab">
      <div className="big">Вкладка в розробці</div>
      <div>{notes[tab]}</div>
    </div>
  )
}
