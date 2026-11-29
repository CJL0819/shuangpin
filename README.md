# 双拼显示（ShuangpinHints）

在 iOS 系统键盘的每个字母键下方显示双拼键位提示，方便确认每个键对应哪些声母/韵母。只作用于系统自带键盘，搜狗、百度等第三方输入法的键盘由它们自己的进程绘制，不会出现这些提示。

![图标](apelin-icon.png)

## 功能

- 每个字母键下方常显当前方案的第二码提示，例如 `zh/ui`、`iang/uang`、`ong/iong`。
- 支持五套方案：小鹤双拼（默认）、微软双拼、自然码、智能ABC、拼音加加。
- 只在中文键盘显示：英文键盘、数字键盘不显示。
- 字号会按键宽自动缩放；一个键放不下两个韵母时先缩字号，再退成只留主韵母。
- 键盘收起即隐藏，切换平面（字母/数字）或旋转时重画。

## 设置

安装后出现在「设置 ▸ 双拼显示」：

- 显示双拼提示（开关）
- 双拼方案（五选一）

偏好域为 `com.owngoal.shuangpin`，改完即生效，无需重启。

## 实现要点

- 键盘由使用它的进程绘制（各个 App 与 SpringBoard），因此过滤器覆盖所有加载 UIKit/UIKitCore 的进程，以及 `kbd`。
- 字母键视图不在 `UIKeyboardImpl` 的关键路径上（那里只有 Shift、删除、空格等），所以不依赖键视图：直接读 `UIKBKeyplaneView` 的 `keyplane`（`UIKBTree`）里 `keysOrderedByPosition` 给出的每个键的名字和位置，按这些位置在键盘平面视图上铺一层不接收触摸的容器来绘制。
- 判断中文键盘也不看输入法语言（切到英文后 `textInputMode` 仍返回 `zh-Hans`），改看键盘数据：空格键显示「空格」为中文键盘，`space` 为英文。
- 提示上画在键盘布局之后（`layoutSubviews`）与键盘显示通知（`UIKeyboardWillShow` 等）触发时，收起时监听 `UIKeyboardWillHide`。

## 构建

项目用 Apelin 在设备上构建：`apelin-project.json` 描述两个产品（tweak dylib 与偏好设置 bundle）及打包布局，没有任何联网构建步骤。发布版为 release 配置，分别打包 roothide（arm64e）与 rootless（arm64 + arm64e）。

`Tools/` 下是开发期用的诊断程序，不参与构建。
