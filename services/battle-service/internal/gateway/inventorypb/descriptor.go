package inventorypb

import (
	"fmt"
	"sync"

	"onlinegame/battle-service/internal/domain"

	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protodesc"
	"google.golang.org/protobuf/reflect/protoreflect"
	"google.golang.org/protobuf/types/descriptorpb"
	"google.golang.org/protobuf/types/dynamicpb"
)

const MethodGetBattleStats = "/onlinegame.inventory.v1.InventoryService/GetBattleStats"

var (
	once               sync.Once
	initErr            error
	fileDescriptor     protoreflect.FileDescriptor
	requestDescriptor  protoreflect.MessageDescriptor
	responseDescriptor protoreflect.MessageDescriptor
	spellDescriptor    protoreflect.MessageDescriptor

	requestPlayerIDField    protoreflect.FieldDescriptor
	responseMaxHPField      protoreflect.FieldDescriptor
	responseBaseDamageField protoreflect.FieldDescriptor
	responseMoveSpeedField  protoreflect.FieldDescriptor
	responseSpellsField     protoreflect.FieldDescriptor

	spellIDField          protoreflect.FieldDescriptor
	spellNameField        protoreflect.FieldDescriptor
	spellKindField        protoreflect.FieldDescriptor
	spellDamageField      protoreflect.FieldDescriptor
	spellSpeedField       protoreflect.FieldDescriptor
	spellRadiusField      protoreflect.FieldDescriptor
	spellSlowFactorField  protoreflect.FieldDescriptor
	spellSlowSecondsField protoreflect.FieldDescriptor
	spellCooldownMsField  protoreflect.FieldDescriptor
)

func NewGetBattleStatsRequest(playerID string) (*dynamicpb.Message, error) {
	if err := ensureDescriptors(); err != nil {
		return nil, err
	}

	msg := dynamicpb.NewMessage(requestDescriptor)
	msg.Set(requestPlayerIDField, protoreflect.ValueOfString(playerID))
	return msg, nil
}

func NewGetBattleStatsResponse() (*dynamicpb.Message, error) {
	if err := ensureDescriptors(); err != nil {
		return nil, err
	}

	return dynamicpb.NewMessage(responseDescriptor), nil
}

func BattleStatsFromResponse(msg *dynamicpb.Message) (domain.BattleStats, error) {
	if err := ensureDescriptors(); err != nil {
		return domain.BattleStats{}, err
	}

	if msg == nil {
		return domain.BattleStats{}, fmt.Errorf("battle stats response is nil")
	}

	stats := domain.BattleStats{
		MaxHP:      int(msg.Get(responseMaxHPField).Int()),
		BaseDamage: int(msg.Get(responseBaseDamageField).Int()),
		MoveSpeed:  msg.Get(responseMoveSpeedField).Float(),
	}

	list := msg.Get(responseSpellsField).List()
	stats.Spells = make([]domain.Spell, 0, list.Len())
	for i := 0; i < list.Len(); i++ {
		sm := list.Get(i).Message()
		stats.Spells = append(stats.Spells, domain.Spell{
			ID:          sm.Get(spellIDField).String(),
			Name:        sm.Get(spellNameField).String(),
			Kind:        sm.Get(spellKindField).String(),
			Damage:      int(sm.Get(spellDamageField).Int()),
			Speed:       sm.Get(spellSpeedField).Float(),
			Radius:      sm.Get(spellRadiusField).Float(),
			SlowFactor:  sm.Get(spellSlowFactorField).Float(),
			SlowSeconds: sm.Get(spellSlowSecondsField).Float(),
			CooldownMs:  int(sm.Get(spellCooldownMsField).Int()),
		})
	}

	return stats, nil
}

func strField(name string, number int32, jsonName string) *descriptorpb.FieldDescriptorProto {
	return &descriptorpb.FieldDescriptorProto{
		Name:     proto.String(name),
		Number:   proto.Int32(number),
		Label:    descriptorpb.FieldDescriptorProto_LABEL_OPTIONAL.Enum(),
		Type:     descriptorpb.FieldDescriptorProto_TYPE_STRING.Enum(),
		JsonName: proto.String(jsonName),
	}
}

func scalarField(name string, number int32, jsonName string, t descriptorpb.FieldDescriptorProto_Type) *descriptorpb.FieldDescriptorProto {
	return &descriptorpb.FieldDescriptorProto{
		Name:     proto.String(name),
		Number:   proto.Int32(number),
		Label:    descriptorpb.FieldDescriptorProto_LABEL_OPTIONAL.Enum(),
		Type:     t.Enum(),
		JsonName: proto.String(jsonName),
	}
}

func ensureDescriptors() error {
	once.Do(func() {
		fileProto := &descriptorpb.FileDescriptorProto{
			Syntax:  proto.String("proto3"),
			Name:    proto.String("player_inventory.proto"),
			Package: proto.String("onlinegame.inventory.v1"),
			MessageType: []*descriptorpb.DescriptorProto{
				{
					Name: proto.String("GetBattleStatsRequest"),
					Field: []*descriptorpb.FieldDescriptorProto{
						strField("player_id", 1, "playerId"),
					},
				},
				{
					Name: proto.String("GetBattleStatsResponse"),
					Field: []*descriptorpb.FieldDescriptorProto{
						scalarField("max_hp", 1, "maxHp", descriptorpb.FieldDescriptorProto_TYPE_INT32),
						scalarField("base_damage", 2, "baseDamage", descriptorpb.FieldDescriptorProto_TYPE_INT32),
						scalarField("move_speed", 3, "moveSpeed", descriptorpb.FieldDescriptorProto_TYPE_DOUBLE),
						{
							Name:     proto.String("spells"),
							Number:   proto.Int32(4),
							Label:    descriptorpb.FieldDescriptorProto_LABEL_REPEATED.Enum(),
							Type:     descriptorpb.FieldDescriptorProto_TYPE_MESSAGE.Enum(),
							TypeName: proto.String(".onlinegame.inventory.v1.Spell"),
							JsonName: proto.String("spells"),
						},
					},
				},
				{
					Name: proto.String("Spell"),
					Field: []*descriptorpb.FieldDescriptorProto{
						strField("id", 1, "id"),
						strField("name", 2, "name"),
						strField("kind", 3, "kind"),
						scalarField("damage", 4, "damage", descriptorpb.FieldDescriptorProto_TYPE_INT32),
						scalarField("speed", 5, "speed", descriptorpb.FieldDescriptorProto_TYPE_DOUBLE),
						scalarField("radius", 6, "radius", descriptorpb.FieldDescriptorProto_TYPE_DOUBLE),
						scalarField("slow_factor", 7, "slowFactor", descriptorpb.FieldDescriptorProto_TYPE_DOUBLE),
						scalarField("slow_seconds", 8, "slowSeconds", descriptorpb.FieldDescriptorProto_TYPE_DOUBLE),
						scalarField("cooldown_ms", 9, "cooldownMs", descriptorpb.FieldDescriptorProto_TYPE_INT32),
					},
				},
			},
			Service: []*descriptorpb.ServiceDescriptorProto{
				{
					Name: proto.String("InventoryService"),
					Method: []*descriptorpb.MethodDescriptorProto{
						{
							Name:       proto.String("GetBattleStats"),
							InputType:  proto.String(".onlinegame.inventory.v1.GetBattleStatsRequest"),
							OutputType: proto.String(".onlinegame.inventory.v1.GetBattleStatsResponse"),
						},
					},
				},
			},
		}

		fileDescriptor, initErr = protodesc.NewFile(fileProto, nil)
		if initErr != nil {
			return
		}

		requestDescriptor = fileDescriptor.Messages().ByName("GetBattleStatsRequest")
		responseDescriptor = fileDescriptor.Messages().ByName("GetBattleStatsResponse")
		spellDescriptor = fileDescriptor.Messages().ByName("Spell")

		requestPlayerIDField = requestDescriptor.Fields().ByName("player_id")
		responseMaxHPField = responseDescriptor.Fields().ByName("max_hp")
		responseBaseDamageField = responseDescriptor.Fields().ByName("base_damage")
		responseMoveSpeedField = responseDescriptor.Fields().ByName("move_speed")
		responseSpellsField = responseDescriptor.Fields().ByName("spells")

		spellIDField = spellDescriptor.Fields().ByName("id")
		spellNameField = spellDescriptor.Fields().ByName("name")
		spellKindField = spellDescriptor.Fields().ByName("kind")
		spellDamageField = spellDescriptor.Fields().ByName("damage")
		spellSpeedField = spellDescriptor.Fields().ByName("speed")
		spellRadiusField = spellDescriptor.Fields().ByName("radius")
		spellSlowFactorField = spellDescriptor.Fields().ByName("slow_factor")
		spellSlowSecondsField = spellDescriptor.Fields().ByName("slow_seconds")
		spellCooldownMsField = spellDescriptor.Fields().ByName("cooldown_ms")
	})

	return initErr
}
