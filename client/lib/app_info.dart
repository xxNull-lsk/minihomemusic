// 默认值与仓库根目录 VERSION 保持一致；使用 build.sh / package.sh 构建时会通过
// --dart-define=CLIENT_VERSION 注入当前版本号。
const String kClientVersion = String.fromEnvironment(
  'CLIENT_VERSION',
  defaultValue: '1.0.37',
);
