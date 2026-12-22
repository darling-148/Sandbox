class Config {
  // Ubuntu 系统解压文件路径
  static const String ubuntuFileName = 'ubuntu-noble-aarch64-pd-v4.18.0.tar.xz';

  // 为满足单文件大小限制，rootfs 资源按分片存放，运行时按序拼接还原。
  static const int ubuntuAssetPartCount = 4;

  static String ubuntuAssetPartName(int index) =>
      '$ubuntuFileName.${index.toString().padLeft(3, '0')}';
}
