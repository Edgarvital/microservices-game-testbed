package domain

import (
	"math"
	"sync"
	"time"
)

type Vector2D struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
}

type BattleStats struct {
	MaxHP      int     `json:"maxHp"`
	BaseDamage int     `json:"baseDamage"`
	MoveSpeed  float64 `json:"moveSpeed"`
	Spells     []Spell `json:"spells"`
}

// Spell e um feitico derivado de uma carta do inventario (vem do inventory via gRPC).
type Spell struct {
	ID          string  `json:"id"`
	Name        string  `json:"name"`
	Kind        string  `json:"kind"` // Fireball | Frost | Lightning
	Damage      int     `json:"damage"`
	Speed       float64 `json:"speed"`
	Radius      float64 `json:"radius"`
	SlowFactor  float64 `json:"slowFactor"`
	SlowSeconds float64 `json:"slowSeconds"`
	CooldownMs  int     `json:"cooldownMs"`
}

type Player struct {
	ID            string   `json:"id"`
	Position      Vector2D `json:"position"`
	TargetPosition Vector2D `json:"targetPosition"`
	MoveSpeed     float64  `json:"moveSpeed"`
	HP            int      `json:"hp"`
	MaxHP         int      `json:"maxHp"`
	BaseDamage    int      `json:"baseDamage"`
	Spells        []Spell  `json:"spells"`
	SlowTicksLeft int      `json:"slowTicks"`
	SlowFactor    float64  `json:"-"`
}

type Projectile struct {
	ID          string   `json:"id"`
	OwnerID     string   `json:"ownerId"`
	Position    Vector2D `json:"position"`
	Velocity    Vector2D `json:"velocity"`
	Damage      int      `json:"damage"`
	Radius      float64  `json:"radius"`
	Kind        string   `json:"kind"`
	SlowFactor  float64  `json:"-"`
	SlowSeconds float64  `json:"-"`
}

type GameStateSnapshot struct {
	MatchID     string       `json:"matchId"`
	TickAtUtc   time.Time    `json:"tickAtUtc"`
	Players     []Player     `json:"players"`
	Projectiles []Projectile `json:"projectiles"`
}

type PlayerInputType string

const (
	InputMove      PlayerInputType = "Move"
	InputCastSpell PlayerInputType = "CastSpell"
)

type PlayerInput struct {
	PlayerID   string
	Type       PlayerInputType
	Target     Vector2D
	SpellIndex int
}

type MatchFoundEvent struct {
	MatchID       string `json:"matchId"`
	ArenaID       string `json:"arenaId"`
	ArenaName     string `json:"arenaName"`
	PlayerAID     string `json:"playerAId"`
	PlayerBID     string `json:"playerBId"`
	PlayerAPower  int    `json:"playerAPower"`
	PlayerBPower  int    `json:"playerBPower"`
}

type GameRoom struct {
	Mu          sync.RWMutex
	MatchID     string
	ArenaID     string
	ArenaName   string
	Players     map[string]*Player
	Projectiles []Projectile
	Inputs      chan PlayerInput
	Snapshots   chan GameStateSnapshot
	createdAt   time.Time
}

func NewGameRoom(matchID, arenaID, arenaName string, playerA, playerB *Player) *GameRoom {
	return &GameRoom{
		MatchID:   matchID,
		ArenaID:   arenaID,
		ArenaName: arenaName,
		Players: map[string]*Player{
			playerA.ID: playerA,
			playerB.ID: playerB,
		},
		Projectiles: make([]Projectile, 0, 16),
		Inputs:      make(chan PlayerInput, 64),
		Snapshots:   make(chan GameStateSnapshot, 8),
		createdAt:   time.Now().UTC(),
	}
}

func NewPlayer(id string, position Vector2D, stats BattleStats) *Player {
	return &Player{
		ID:            id,
		Position:      position,
		TargetPosition: position,
		MoveSpeed:     stats.MoveSpeed,
		HP:            stats.MaxHP,
		MaxHP:         stats.MaxHP,
		BaseDamage:    stats.BaseDamage,
		Spells:        stats.Spells,
	}
}

func (r *GameRoom) HasPlayer(playerID string) bool {
	r.Mu.RLock()
	defer r.Mu.RUnlock()
	_, ok := r.Players[playerID]
	return ok
}

func (r *GameRoom) HandleInput(input PlayerInput) {
	r.Mu.Lock()
	defer r.Mu.Unlock()

	player, ok := r.Players[input.PlayerID]
	if !ok {
		return
	}

	switch input.Type {
	case InputMove:
		player.TargetPosition = input.Target
	case InputCastSpell:
		direction := Vector2D{X: input.Target.X - player.Position.X, Y: input.Target.Y - player.Position.Y}
		length := math.Hypot(direction.X, direction.Y)
		if length == 0 {
			return
		}

		// Seleciona o feitico (carta) pelo indice; sem cartas, cai no projetil generico.
		speed, damage, radius := 18.0, player.BaseDamage, 0.6
		kind, slowFactor, slowSeconds := "", 0.0, 0.0
		if n := len(player.Spells); n > 0 {
			idx := input.SpellIndex
			if idx < 0 || idx >= n {
				idx = 0
			}
			sp := player.Spells[idx]
			speed, damage, radius = sp.Speed, sp.Damage, sp.Radius
			kind, slowFactor, slowSeconds = sp.Kind, sp.SlowFactor, sp.SlowSeconds
			if speed <= 0 {
				speed = 18
			}
			if radius <= 0 {
				radius = 0.6
			}
		}

		velocity := Vector2D{X: direction.X / length * speed, Y: direction.Y / length * speed}
		r.Projectiles = append(r.Projectiles, Projectile{
			ID:          randomID(),
			OwnerID:     player.ID,
			Position:    player.Position,
			Velocity:    velocity,
			Damage:      damage,
			Radius:      radius,
			Kind:        kind,
			SlowFactor:  slowFactor,
			SlowSeconds: slowSeconds,
		})
	}
}

func (r *GameRoom) Snapshot() GameStateSnapshot {
	r.Mu.RLock()
	defer r.Mu.RUnlock()
	return r.SnapshotLocked()
}

func (r *GameRoom) SnapshotLocked() GameStateSnapshot {

	players := make([]Player, 0, len(r.Players))
	for _, player := range r.Players {
		players = append(players, *player)
	}

	projectiles := make([]Projectile, len(r.Projectiles))
	copy(projectiles, r.Projectiles)

	return GameStateSnapshot{
		MatchID:     r.MatchID,
		TickAtUtc:   time.Now().UTC(),
		Players:     players,
		Projectiles: projectiles,
	}
}
