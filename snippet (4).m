// Tweak.xm — BrawlBot 本体（オートエイム / 弾除け / 合成タッチ）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#include <string.h>
#include <math.h>
#include "Config.h"

// =========================================================
// 0. 合成タッチ（IOHIDEvent を画面へ流す）
// =========================================================
extern "C" {
typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef double IOHIDFloat;
typedef uint32_t IOOptionBits;

IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t,
    IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, Boolean, Boolean, IOOptionBits);
IOHIDEventRef IOHIDEventCreateDigitizerFingerEventWithQuality(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
    IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat, IOHIDFloat,
    Boolean, Boolean, IOOptionBits);
void IOHIDEventAppendEvent(IOHIDEventRef, IOHIDEventRef);
void IOHIDEventSetIntegerValue(IOHIDEventRef, uint32_t, int);
void IOHIDEventSetSenderID(IOHIDEventRef, uint64_t);
IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef, IOHIDEventRef);
}

enum { kTransducerFinger = 2, kTransducerHand = 3 };
enum { kDE_Range = 0x01, kDE_Touch = 0x02, kDE_Position = 0x04 };
static const uint32_t kDigitizerBase = 11u << 16;   // kIOHIDEventTypeDigitizer
enum {
    kF_X = kDigitizerBase, kF_Y, kF_Z, kF_ButtonMask, kF_Type, kF_Index, kF_Identity,
    kF_EventMask, kF_Range, kF_Touch, kF_Pressure, kF_AuxPressure, kF_Twist,
    kF_TiltX, kF_TiltY, kF_Altitude, kF_Azimuth, kF_Quality, kF_Density,
    kF_Irregularity, kF_MajorRadius, kF_MinorRadius, kF_Collection,
    kF_CollectionChord, kF_ChildEventMask, kF_IsDisplayIntegrated
};

static UIInterfaceOrientation currentOrientation(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState == UISceneActivationStateForegroundActive) return ws.interfaceOrientation;
        }
    }
    return UIInterfaceOrientationLandscapeRight;
}

static void hidSend(uint32_t index, uint32_t identity, uint32_t mask, bool touching, float nx, float ny) {
    uint64_t t = mach_absolute_time();
    IOHIDEventRef hand = IOHIDEventCreateDigitizerEvent(kCFAllocatorDefault, t, kTransducerHand, 0, 0, 0, 0,
                                                        0, 0, 0, 0, 0, false, false, 0);
    IOHIDEventSetIntegerValue(hand, kF_IsDisplayIntegrated, 1);
    IOHIDEventSetIntegerValue(hand, kF_EventMask, touching ? (kDE_Range | kDE_Touch | kDE_Position) : kDE_Range);
    IOHIDEventSetIntegerValue(hand, kF_Range, touching ? 1 : 0);
    IOHIDEventSetIntegerValue(hand, kF_Touch, touching ? 1 : 0);

    IOHIDEventRef finger = IOHIDEventCreateDigitizerFingerEventWithQuality(kCFAllocatorDefault, t, index, identity,
        mask, nx, ny, 0, 0, 0, 5.0, 5.0, 1.0, 1.0, 1.0, touching ? 1 : 0, touching ? 1 : 0, 0);
    IOHIDEventSetIntegerValue(finger, kF_IsDisplayIntegrated, 1);
    IOHIDEventAppendEvent(hand, finger);
    CFRelease(finger);

    static IOHIDEventSystemClientRef client = nullptr;
    if (!client) client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    IOHIDEventSetSenderID(hand, 0x000000010000027FULL);
    IOHIDEventSystemClientDispatchEvent(client, hand);
    CFRelease(hand);
}

static void screenLandscapeSize(float &w, float &h) {
    CGSize nb = UIScreen.mainScreen.nativeBounds.size;
    CGFloat sc = UIScreen.mainScreen.nativeScale;
    float pw = (float)(nb.width / sc), ph = (float)(nb.height / sc);
    if (pw > ph) { w = pw; h = ph; } else { w = ph; h = pw; }
}

// 横向き画面の割合 (0..1) → IOHID の正規化座標 (0..1)
static void landscapeTouch(uint32_t index, uint32_t identity, uint32_t mask, bool touching, float fx, float fy) {
    CGSize nb = UIScreen.mainScreen.nativeBounds.size;
    CGFloat sc = UIScreen.mainScreen.nativeScale;
    float pw = (float)(nb.width / sc), ph = (float)(nb.height / sc);
    if (pw > ph) { float t = pw; pw = ph; ph = t; }
    float lx = fx * ph, ly = fy * pw;
    float nx, ny;
    UIInterfaceOrientation o = currentOrientation();
    if (o == UIInterfaceOrientationLandscapeLeft) {        // ホームボタンが右（端末を左に回す）
        nx = ly / pw; ny = (ph - lx) / ph;
    } else if (o == UIInterfaceOrientationLandscapeRight) { // ホームボタンが左（端末を右に回す）
        nx = (pw - ly) / pw; ny = lx / ph;
    } else {
        nx = fx; ny = fy;
    }
    hidSend(index, identity, mask, touching, nx, ny);
}

struct Stick {
    uint32_t index = 0, identity = 0;
    bool active = false;
    float cx = 0, cy = 0;   // 現在位置（横向き画面のpt）
};

static void stickSend(const Stick &s, uint32_t mask, bool touching) {
    float w, h; screenLandscapeSize(w, h);
    landscapeTouch(s.index, s.identity, mask, touching, s.cx / w, s.cy / h);
}
static void stickDown(Stick &s, float x, float y) { s.cx = x; s.cy = y; s.active = true; stickSend(s, kDE_Range | kDE_Touch, true); }
static void stickMove(Stick &s, float x, float y) { s.cx = x; s.cy = y; stickSend(s, kDE_Position, true); }
static void stickUp(Stick &s) { s.active = false; stickSend(s, kDE_Range | kDE_Touch, false); }

// スティックを「中心に押す→倒す→離す」
static void driveStick(Stick &s, float cxFrac, float cyFrac, float dxPts, float dyPts, bool want) {
    float w, h; screenLandscapeSize(w, h);
    if (!want) { if (s.active) stickUp(s); return; }
    float cx = cxFrac * w, cy = cyFrac * h;
    float tx = cx + dxPts, ty = cy + dyPts;
    if (!s.active) {
        stickDown(s, cx, cy);
        stickMove(s, tx, ty);
    } else if (fabsf(tx - s.cx) > 0.5f || fabsf(ty - s.cy) > 0.5f) {
        stickMove(s, tx, ty);
    }
}

// =========================================================
// 1. il2cpp API（libil2cpp がエクスポートしている関数を dlsym で拾う）
// =========================================================
typedef struct Il2CppDomain Il2CppDomain;
typedef struct Il2CppAssembly Il2CppAssembly;
typedef struct Il2CppImage Il2CppImage;
typedef struct Il2CppClass Il2CppClass;
typedef struct FieldInfo FieldInfo;

static Il2CppDomain *(*api_domain_get)(void);
static const Il2CppAssembly **(*api_domain_get_assemblies)(Il2CppDomain *, size_t *);
static const Il2CppImage *(*api_assembly_get_image)(const Il2CppAssembly *);
static const char *(*api_image_get_name)(const Il2CppImage *);
static Il2CppClass *(*api_class_from_name)(const Il2CppImage *, const char *, const char *);
static FieldInfo *(*api_class_get_field_from_name)(Il2CppClass *, const char *);
static size_t (*api_field_get_offset)(FieldInfo *);
static void (*api_field_static_get_value)(FieldInfo *, void *);

static bool loadIl2Cpp(void) {
#define LOAD(name) api_##name = (decltype(api_##name))dlsym(RTLD_DEFAULT, "il2cpp_" #name)
    LOAD(domain_get);
    LOAD(domain_get_assemblies);
    LOAD(assembly_get_image);
    LOAD(image_get_name);
    LOAD(class_from_name);
    LOAD(class_get_field_from_name);
    LOAD(field_get_offset);
    LOAD(field_static_get_value);
#undef LOAD
    return api_domain_get && api_domain_get_assemblies && api_assembly_get_image &&
           api_image_get_name && api_class_from_name && api_class_get_field_from_name &&
           api_field_get_offset && api_field_static_get_value;
}

static Il2CppImage *findImage(const char *name) {
    size_t count = 0;
    const Il2CppAssembly **asms = api_domain_get_assemblies(api_domain_get(), &count);
    if (!asms) return nullptr;
    for (size_t i = 0; i < count; i++) {
        const Il2CppImage *img = api_assembly_get_image(asms[i]);
        const char *n = img ? api_image_get_name(img) : nullptr;
        if (n && strcmp(n, name) == 0) return (Il2CppImage *)img;
    }
    return nullptr;
}

// =========================================================
// 2. ゲーム状態の読み取り
// =========================================================
struct Vec2 { float x, y; };
struct Enemy { Vec2 pos, vel; float radius; int team, hp; };
struct Bullet { Vec2 pos, vel; float radius; };
struct Snapshot {
    Vec2 self, selfVel;
    float selfRadius; int selfTeam;
    Enemy enemies[8]; int enemyCount;
    Bullet bullets[32]; int bulletCount;
};

struct Layout {
    bool ok = false;
    FieldInfo *battleSingleton = nullptr;
    size_t battleLocal = 0, battlePlayers = 0, battleBullets = 0;
    bool hasBullets = false;
    size_t playerPos = 0, playerVel = 0, playerTeam = 0, playerHp = 0, playerRadius = 0;
    bool hasPlayerVel = false, hasPlayerTeam = false, hasPlayerHp = false, hasPlayerRadius = false;
    size_t bulletPos = 0, bulletVel = 0, bulletRadius = 0;
    bool hasBulletRadius = false;
};
static Layout gLayout;

static FieldInfo *fieldOf(Il2CppClass *k, const char *name, size_t *offOut) {
    if (!k || !name || !name[0]) return nullptr;
    FieldInfo *f = api_class_get_field_from_name(k, name);
    if (!f) return nullptr;
    if (offOut) *offOut = api_field_get_offset(f);
    return f;
}

static bool resolveLayout(void) {
    if (!loadIl2Cpp()) return false;
    Il2CppImage *img = findImage(CFG_ASSEMBLY);
    if (!img) { NSLog(@"[BrawlBot] assembly %s not found", CFG_ASSEMBLY); return false; }

    Il2CppClass *battle = api_class_from_name(img, CFG_NAMESPACE, CFG_BATTLE_CLASS);
    if (!battle) { NSLog(@"[BrawlBot] class %s not found", CFG_BATTLE_CLASS); return false; }
    gLayout.battleSingleton = fieldOf(battle, CFG_BATTLE_STATIC, nullptr);
    if (!gLayout.battleSingleton) { NSLog(@"[BrawlBot] static %s not found", CFG_BATTLE_STATIC); return false; }
    if (!fieldOf(battle, CFG_BATTLE_LOCAL, &gLayout.battleLocal)) { NSLog(@"[BrawlBot] field %s not found", CFG_BATTLE_LOCAL); return false; }
    if (!fieldOf(battle, CFG_BATTLE_PLAYERS, &gLayout.battlePlayers)) { NSLog(@"[BrawlBot] field %s not found", CFG_BATTLE_PLAYERS); return false; }

    size_t off = 0;
    if (fieldOf(battle, CFG_BATTLE_BULLETS, &off)) { gLayout.hasBullets = true; gLayout.battleBullets = off; }

    Il2CppClass *player = api_class_from_name(img, CFG_NAMESPACE, CFG_PLAYER_CLASS);
    if (!player) { NSLog(@"[BrawlBot] class %s not found", CFG_PLAYER_CLASS); return false; }
    if (!fieldOf(player, CFG_PLAYER_POS, &gLayout.playerPos)) { NSLog(@"[BrawlBot] field %s not found", CFG_PLAYER_POS); return false; }
    if (fieldOf(player, CFG_PLAYER_VEL, &off)) { gLayout.hasPlayerVel = true; gLayout.playerVel = off; }
    if (fieldOf(player, CFG_PLAYER_TEAM, &off)) { gLayout.hasPlayerTeam = true; gLayout.playerTeam = off; }
    if (fieldOf(player, CFG_PLAYER_HP, &off)) { gLayout.hasPlayerHp = true; gLayout.playerHp = off; }
    if (fieldOf(player, CFG_PLAYER_RADIUS, &off)) { gLayout.hasPlayerRadius = true; gLayout.playerRadius = off; }

    if (gLayout.hasBullets && CFG_BULLET_CLASS[0]) {
        Il2CppClass *bullet = api_class_from_name(img, CFG_NAMESPACE, CFG_BULLET_CLASS);
        bool okb = bullet && fieldOf(bullet, CFG_BULLET_POS, &gLayout.bulletPos) && fieldOf(bullet, CFG_BULLET_VEL, &gLayout.bulletVel);
        gLayout.hasBullets = okb;
        if (okb && fieldOf(bullet, CFG_BULLET_RADIUS, &off)) { gLayout.hasBulletRadius = true; gLayout.bulletRadius = off; }
    } else {
        gLayout.hasBullets = false;
    }

    gLayout.ok = true;
    NSLog(@"[BrawlBot] layout resolved (bullets=%d)", gLayout.hasBullets);
    return true;
}

static inline void *ptrAt(void *base, size_t off) { return *(void **)((char *)base + off); }
static inline int listCount(void *list) {
    if (!list) return 0;
    int n = *(int *)((char *)list + 0x18);       // List<T>._size
    return (n > 0 && n < 4096) ? n : 0;
}
static inline void *listAt(void *list, int i) {
    void *items = *(void **)((char *)list + 0x10); // List<T>._items
    if (!items) return nullptr;
    return *(void **)((char *)items + 0x20 + i * 8); // 配列要素
}

static bool readSnapshot(Snapshot &out) {
    if (!gLayout.ok) return false;
    void *battle = nullptr;
    api_field_static_get_value(gLayout.battleSingleton, &battle);
    if (!battle) return false;
    void *local = ptrAt(battle, gLayout.battleLocal);
    if (!local) return false;
    void *players = ptrAt(battle, gLayout.battlePlayers);
    if (!players) return false;

    out.self = *(Vec2 *)((char *)local + gLayout.playerPos);
    out.selfVel = gLayout.hasPlayerVel ? *(Vec2 *)((char *)local + gLayout.playerVel) : Vec2{0, 0};
    float sr = gLayout.hasPlayerRadius ? *(float *)((char *)local + gLayout.playerRadius) : 0;
    out.selfRadius = sr > 0.05f ? sr : PLAYER_RADIUS_DEFAULT;
    out.selfTeam = gLayout.hasPlayerTeam ? *(int *)((char *)local + gLayout.playerTeam) : -1;

    int n = listCount(players);
    out.enemyCount = 0;
    for (int i = 0; i < n && out.enemyCount < 8; i++) {
        void *p = listAt(players, i);
        if (!p || p == local) continue;
        Enemy &e = out.enemies[out.enemyCount];
        e.pos = *(Vec2 *)((char *)p + gLayout.playerPos);
        e.vel = gLayout.hasPlayerVel ? *(Vec2 *)((char *)p + gLayout.playerVel) : Vec2{0, 0};
        float r = gLayout.hasPlayerRadius ? *(float *)((char *)p + gLayout.playerRadius) : 0;
        e.radius = r > 0.05f ? r : PLAYER_RADIUS_DEFAULT;
        e.team = gLayout.hasPlayerTeam ? *(int *)((char *)p + gLayout.playerTeam) : -1;
        e.hp = gLayout.hasPlayerHp ? *(int *)((char *)p + gLayout.playerHp) : 1;
        if (gLayout.hasPlayerTeam && e.team == out.selfTeam) continue;
        if (gLayout.hasPlayerHp && e.hp <= 0) continue;
        out.enemyCount++;
    }

    out.bulletCount = 0;
    if (gLayout.hasBullets) {
        void *bullets = ptrAt(battle, gLayout.battleBullets);
        int bn = listCount(bullets);
        for (int i = 0; i < bn && out.bulletCount < 32; i++) {
            void *b = listAt(bullets, i);
            if (!b) continue;
            Bullet &bb = out.bullets[out.bulletCount];
            bb.pos = *(Vec2 *)((char *)b + gLayout.bulletPos);
            bb.vel = *(Vec2 *)((char *)b + gLayout.bulletVel);
            float r = gLayout.hasBulletRadius ? *(float *)((char *)b + gLayout.bulletRadius) : 0;
            bb.radius = r > 0.02f ? r : BULLET_RADIUS_DEFAULT;
            out.bulletCount++;
        }
    }
    return true;
}

// =========================================================
// 3. ボット本体（毎フレーム：弾除け→オートエイム→スティック操作）
// =========================================================
static Stick gMoveStick, gAimStick;
static int gAimPhase = 0;          // 0=待機 1=押してエイム中 2=離した後のクールダウン
static double gAimAt = 0.0;

@interface Bot : NSObject
@end

@implementation Bot {
    CADisplayLink *_link;
}

+ (instancetype)shared {
    static Bot *b;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ b = [Bot new]; });
    return b;
}

- (instancetype)init {
    if ((self = [super init])) {
        gMoveStick.index = 1; gMoveStick.identity = 2;
        gAimStick.index = 2; gAimStick.identity = 3;
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    return self;
}

- (void)tick {
    double now = CACurrentMediaTime();
    Snapshot s;
    if (!gLayout.ok) return;
    if (!readSnapshot(s)) {
        if (gMoveStick.active) stickUp(gMoveStick);
        if (gAimStick.active) stickUp(gAimStick);
        gAimPhase = 0;
        return;
    }

    // ---------- 弾除け ----------
    float mx = 0, my = 0;
    for (int i = 0; i < s.bulletCount; i++) {
        Bullet &b = s.bullets[i];
        float vx = b.vel.x - s.selfVel.x, vy = b.vel.y - s.selfVel.y;
        float vv = vx * vx + vy * vy;
        if (vv < 1e-3f) continue;
        float px = s.self.x - b.pos.x, py = s.self.y - b.pos.y;
        float R = s.selfRadius + b.radius + DODGE_MARGIN;
        float a = vv, bq = 2 * (px * vx + py * vy), c = px * px + py * py - R * R;
        float t = 0; bool hit = false;
        if (c < 0) {
            hit = bq < 0; t = 0.02f;
        } else {
            float disc = bq * bq - 4 * a * c;
            if (disc >= 0) {
                t = (-bq - sqrtf(disc)) / (2 * a);
                if (t >= 0 && t <= DODGE_LOOKAHEAD) hit = true;
            }
        }
        if (!hit) continue;
        float len = sqrtf(vv);
        float ex = -vy / len, ey = vx / len;
        if (px * ex + py * ey < 0) { ex = -ex; ey = -ey; }
        float wgt = 1.0f / (0.12f + t);
        mx += ex * wgt; my += ey * wgt;
    }
    float ml = sqrtf(mx * mx + my * my);
    if (ml > 1e-4f) { mx /= ml; my /= ml; }

    // ---------- オートエイム ----------
    int best = -1; float bestD = AIM_RANGE * AIM_RANGE;
    for (int i = 0; i < s.enemyCount; i++) {
        float dx = s.enemies[i].pos.x - s.self.x, dy = s.enemies[i].pos.y - s.self.y;
        float d = dx * dx + dy * dy;
        if (d < bestD) { bestD = d; best = i; }
    }
    float ax = 0, ay = 0; bool hasTarget = best >= 0;
    if (hasTarget) {
        Enemy &e = s.enemies[best];
        float t = sqrtf(bestD) / SHOT_SPEED * BULLET_LEAD;
        float tx = e.pos.x + e.vel.x * t - s.self.x;
        float ty = e.pos.y + e.vel.y * t - s.self.y;
        float l = sqrtf(tx * tx + ty * ty);
        if (l > 1e-4f) { ax = tx / l; ay = ty / l; } else { hasTarget = false; }
    }
    float ySign = WORLD_Y_DOWN ? 1.0f : -1.0f;   // スティックのYは画面下向きが+

    // ---------- 移動スティック ----------
    if (ml > 1e-4f) {
        driveStick(gMoveStick, MOVE_STICK_CX, MOVE_STICK_CY,
                   mx * STICK_RADIUS_PT, my * ySign * STICK_RADIUS_PT, true);
    } else {
        driveStick(gMoveStick, MOVE_STICK_CX, MOVE_STICK_CY, 0, 0, false);
    }

    // ---------- 攻撃スティック（押す→離すで発射）----------
    if (gAimPhase == 1) { // 押している
        if (!hasTarget) {
            stickUp(gAimStick); gAimPhase = 2; gAimAt = now + 0.14;
        } else {
            driveStick(gAimStick, AIM_STICK_CX, AIM_STICK_CY,
                       ax * STICK_RADIUS_PT, ay * ySign * STICK_RADIUS_PT, true);
            if (now >= gAimAt) { stickUp(gAimStick); gAimPhase = 2; gAimAt = now + 0.14; }
        }
    } else if (now >= gAimAt) {
        if (hasTarget) {
            driveStick(gAimStick, AIM_STICK_CX, AIM_STICK_CY,
                       ax * STICK_RADIUS_PT, ay * ySign * STICK_RADIUS_PT, true);
            gAimPhase = 1; gAimAt = now + 0.10;
        } else {
            if (gAimStick.active) stickUp(gAimStick);
            gAimPhase = 0;
        }
    }
}
@end

// =========================================================
// 4. 起動処理（il2cpp のロードを待って名前解決。だめなら2秒ごとに再挑戦）
// =========================================================
static void tryResolve(void) {
    if (resolveLayout()) return;
    static int tries = 0;
    if (++tries < 30) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            tryResolve();
        });
    }
}

__attribute__((constructor))
static void brawlbot_init(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [Bot shared];
        tryResolve();
    });
}