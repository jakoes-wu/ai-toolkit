// 测试用扩展脚本：节点是测试机上的本地代理（node.yaml）
function main(config) {
  config.proxies = [
    { name: "demo-node", type: "ss", server: "127.0.0.1", port: 18388, cipher: "aes-128-gcm", password: "demo-only", udp: true },
  ];
  config["proxy-groups"] = [{ name: "demo-exit", type: "select", proxies: ["demo-node"] }];
  config.listeners = [
    { name: "demo-7901", type: "mixed", port: 7901, listen: "127.0.0.1", proxy: "demo-node" },
  ];
  config.rules = ["MATCH,demo-exit"];
  return config;
}
