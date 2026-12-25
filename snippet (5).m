// ============================================================
//  Config.h — ゲーム更新のたびにここだけ書き換える
//  ※クラス名・フィールド名は例なので、必ず自分の dump.cs で確認する
// ============================================================
#pragma once

#define CFG_ASSEMBLY          "Assembly-CSharp.dll"
#define CFG_NAMESPACE         ""

// 試合中だけ値が入る static フィールドを持つクラス
#define CFG_BATTLE_CLASS      "LogicBattle"
#define CFG_BATTLE_STATIC     "instance"
#define CFG_BATTLE_LOCAL      "localPlayer"
#define CFG_BATTLE_PLAYERS    "players"
#define CFG_BATTLE_BULLETS    "projectiles"   // 無ければ ""（弾除けOFF）

// プレイヤー
#define CFG_PLAYER_CLASS      "BattlePlayer"
#define CFG_PLAYER_POS        "pos"           // float x, float y が連続
#define CFG_PLAYER_VEL        "vel"           // 無ければ ""（速度0扱い）
#define CFG_PLAYER_TEAM       "team"
#define CFG_PLAYER_HP         "hp"            // 無ければ ""
#define CFG_PLAYER_RADIUS     "radius"        // 無ければ ""（固定値）

// 弾
#define CFG_BULLET_CLASS      "Projectile"
#define CFG_BULLET_POS        "pos"
#define CFG_BULLET_VEL        "vel"
#define CFG_BULLET_RADIUS     "radius"        // 無ければ ""（固定値）

// ---- ゲーム世界 ----
// ワールドのYが画面上向きなら 0、画面下向きなら 1（弾除けの向きが逆になる場合はここ）
#define WORLD_Y_DOWN          0

// ---- オートエイム ----
#define AIM_RANGE             8.5f
#define SHOT_SPEED            16.0f
#define BULLET_LEAD           0.85f

// ---- 弾除け ----
#define DODGE_LOOKAHEAD       0.80f
#define DODGE_MARGIN          0.35f
#define PLAYER_RADIUS_DEFAULT 0.55f
#define BULLET_RADIUS_DEFAULT 0.25f

// ---- 画面タッチ（横向き画面の左上原点の割合）----
#define AIM_STICK_CX          0.845f   // 攻撃ボタンの中心
#define AIM_STICK_CY          0.800f
#define MOVE_STICK_CX         0.180f   // 移動スティックを置く地点
#define MOVE_STICK_CY         0.760f
#define STICK_RADIUS_PT       70.0f    // スティックを倒す最大距離(pt)