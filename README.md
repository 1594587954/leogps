# LeoGPS

替代 Nnzs 的定位桥接 App：把 iPhone 的 GPS 坐标拼成 NMEA 语句，每秒写给蓝牙尾插。

## v2.8（build 18）

基于 Nnzs 抓包还原和 v2.7 复刻工程重新生成的版本。Leo 协议及 v2.7 的坐标换算、旧尾插候选通道、极简选点/搜索界面保持原实现；本次通过 iOS 模拟器重新构建并执行全量门禁。LBS123456 的协议仍待硬件确认，本版本不把未验证的旧尾插写入方式标为已支持。

## v2.9（build 19）

Leo 握手回执提前到达时，等全部服务发现后再启动定位发送，并保证每个连接只启动一个发送定时器。LBS123456 的 FF02 若同时支持 Write 与 Write Without Response，会先后把两种写法作为独立候选，用系统位置是否接管来决定切换；旧协议仍需真机验证。

## v3.0（build 22）

应用名称改为「落点」。界面改为明亮地图、顶部搜索、单一地图定位控件和紧凑底部控制面板；设备、重连、日志放在面板操作栏。保留选点、搜索、自动连接、发送、GCJ-02 纠偏和日志能力，日志页增加系统分享入口。

## v3.1（build 23）

底部面板持续显示手机当前定位（地图坐标）及其与发送目标的距离，便于核对手选点和系统实际定位。识别旧 LBS 尾插后，在日志中说明 BLE GATT 未提供 MFi 认证有效期信息，因此 App 无法据此判断认证是否过期。

## v3.2（build 24）

按「落点」现有功能重整模块和界面：坐标系换算、坐标输入解析、NMEA 组帧、尾插通道选择及定位接管判定拆为独立领域模块；诊断日志和附近设备列表拆为独立页面。主界面采用新的位置控制台布局，持续显示目标坐标与手机实况坐标；手动点地图会让地图中心精确落在目标上，同时保留当前缩放级别。新增 XCTest 覆盖坐标换算、输入边界、NMEA 校验与帧长、旧尾插通道选择和接管判断。

旧 LBS 的帧格式和 MFi 认证有效期依然无法从现有 GATT 信息确认。标准 NMEA 只是待验证候选，不能把 BLE 写入成功当作尾插已采纳坐标。

协议全部来自 `sysdiagnose` 里抓到的真实会话，见 `../unpacked/Leo协议还原报告.md`。

## 协议对照

| 项目 | 值 |
|---|---|
| 认证服务 | `0000FAA1-0000-1000-8000-00805F8C12AB` |
| 认证写入 | `000021E1-0000-1000-8000-00805F8C12AB` |
| 认证回执 | `000021E2-0000-1000-8000-00805F8C12AB`（Notify） |
| GPS 服务 | `0000FBB2-0000-1000-8000-00805F8C12AB` |
| GPS 写入 | `000032E1-0000-1000-8000-00805F8C12AB` |
| 帧格式 | `$GPGGA,...` + `$GPRMC,...`，共 138 字节，无校验和，明文 ASCII |
| 频率 | 1 Hz |

握手：

```
连接 → 订阅 21E2 → 写 21E1（任意字符串）→ 收到 "authSuc" → 回写 21E1 "authSuc"
     → 每秒写 32E1（NMEA 138 字节）
```

## 目录

```
leogps/
├── project.yml                  XcodeGen 工程定义（含 Info.plist 全部权限）
├── LeoGPS/
│   ├── LeoGPSApp.swift          入口
│   ├── AppModel.swift           BLE + 定位 + NMEA 组帧
│   └── ContentView.swift        界面
└── .github/workflows/build.yml  云端编译，产出未签名 ipa
```

## 编译（不需要 Mac）

1. 在 GitHub 新建一个空仓库（Private 或 Public 都行）
2. 把本目录推到仓库根目录：

```bash
cd leogps
git init
git add .
git commit -m "init"
git branch -M main
git remote add origin https://github.com/<你的用户名>/leogps.git
git push -u origin main
```

3. 推送后 GitHub 会自动跑 `Build IPA`，约 3–5 分钟
4. 进仓库 → Actions → 最新一次运行 → 底部 Artifacts → 下载 `LeoGPS-ipa`
5. 解压得到 `LeoGPS.ipa`

## 安装到 iPhone（Windows 即可）

用 **Sideloadly**（免费）：

1. 下载：https://sideloadly.io/
2. iPhone 用数据线连电脑，信任此电脑
3. Sideloadly 里选择 `LeoGPS.ipa`，Apple ID 填你的
4. 点 Start，输入密码（会用于生成签名，不走网络明文）
5. 手机 设置 → 通用 → VPN 与设备管理 → 信任你的 Apple ID
6. 打开 App

免费 Apple ID 签名 **7 天有效**，到期用同样方式重签一次。
付费开发者证书（688/年）签名 **1 年有效**。

## 使用

1. 打开 App，允许蓝牙、允许定位（**选「始终」**，否则锁屏后停止）
2. 尾插上电，App 自动扫描 `Leo` / `LBS` 开头的设备并连接
3. 状态变成「已连接 · 正在发送定位」即成功
4. 锁屏也可以继续跑，前提是定位权限是「始终」

## 注意

- **iOS 需要后台定位才能保持运行**，所以状态栏会有一个定位箭头，正常现象
- 免费签名到期后 App 会闪退，这不是 bug，重签即可
- 尾插是独占连接，App 运行时 Nnzs 连不上（反之亦然）
