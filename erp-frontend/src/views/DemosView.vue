<script setup lang="ts">
import { ElAlert, ElCard, ElTag } from 'element-plus'

interface DemoEntry {
  name: string
  focus: string
  observe: string
  boundary: string
}

const demos: DemoEntry[] = [
  {
    name: 'Nacos 配置与注册',
    focus: '核对 erp-local Namespace 与 MOTO_ERP Group 下的配置加载、服务注册和允许范围内的动态刷新。',
    observe: '服务列表中的实例、/actuator/health 结果以及配置刷新日志。',
    boundary: '控制台只通过 SSH 隧道访问，页面不提供直连地址。',
  },
  {
    name: 'Seata AT 库存预占',
    focus: '观察销售确认与取消时两个 Schema 的全局提交和强制回滚。',
    observe: '同一 XID、erp_sales/erp_inventory 的 undo_log 与业务数据最终状态。',
    boundary: '演示由后端链路和脚本触发，本页不伪造事务结果。',
  },
  {
    name: 'RocketMQ 异步事件',
    focus: '核对发货/收货事件的真实生产与消费、重试、重复投递和 traceparent 恢复。',
    observe: 'eventId、Topic、消费组、重试次数与消费端日志中的 traceId。',
    boundary: 'Broker 与控制台不向两个 VM 外部地址发布端口。',
  },
  {
    name: 'Sentinel 流控与熔断',
    focus: '验证 Gateway 限流和查询慢调用规则，以及规则从版本化配置加载。',
    observe: 'Dashboard 中的真实请求指标、限流响应和降级标识。',
    boundary: 'Dashboard 只绑定 VM 回环地址，通过 SSH 隧道查看。',
  },
]

const stages = [
  { label: '登录、权限与基础资料', value: '阶段 2 · 已提供' },
  { label: 'CRM、销售订单与库存 AT', value: '阶段 3 · 前端已提供' },
  { label: '采购、发货与财务', value: '阶段 4 · 后续' },
  { label: '生产与看板', value: '阶段 5 · 后续' },
  { label: '容错与演示手册', value: '阶段 6 · 后续' },
]
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>中间件学习演示</h1>
        <p>
          本页保留阶段 1 的中间件观察入口。阶段 2 已提供登录、权限、基础资料和 BOM 管理；
          阶段 3 前端已提供联系人、商机、跟进、销售订单和库存查询页面，
          但发货、采购、生产、财务等后续功能仍未实现。
        </p>
      </div>
      <ElTag type="info" effect="plain">阶段 1 学习入口</ElTag>
    </div>

    <ElAlert
      type="info"
      :closable="false"
      show-icon
      title="这不是中间件健康面板"
    >
      本页只说明每一项演示的观察点。真实结果来自容器、后端链路和验收脚本；页面不会把未接入的组件显示为健康。
    </ElAlert>

    <div class="demo-grid">
      <ElCard v-for="demo in demos" :key="demo.name" class="demo-card">
        <template #header>{{ demo.name }}</template>
        <p><strong>学习重点：</strong>{{ demo.focus }}</p>
        <p><strong>观察点：</strong>{{ demo.observe }}</p>
        <p class="demo-boundary">{{ demo.boundary }}</p>
      </ElCard>
    </div>

    <ElCard class="roadmap-card">
      <template #header>后续阶段入口</template>
      <ul class="roadmap-list">
        <li v-for="stage in stages" :key="stage.label">
          <span>{{ stage.label }}</span>
          <span>{{ stage.value }}</span>
        </li>
      </ul>
    </ElCard>
  </section>
</template>
