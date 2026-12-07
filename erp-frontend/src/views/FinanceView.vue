<script setup lang="ts">
import { computed, ref } from 'vue'
import { ElCard, ElTabPane, ElTabs } from 'element-plus'
import FinanceLedgerPanel from '../components/finance/FinanceLedgerPanel.vue'
import { useAuthStore } from '../stores/auth'

const auth = useAuthStore()
const canWrite = computed(
  () =>
    auth.hasAuthority('finance:write') ||
    auth.hasAuthority('finance:settlement:write'),
)
const activeTab = ref<'receivable' | 'payable'>('receivable')
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>财务</h1>
        <p>
          应收应付按发货/收货完成事件入账，展示原始金额、已核销金额、余额和状态。
          收款或付款可多次核销，金额必须大于 0 且不超过当前余额。
        </p>
      </div>
    </div>

    <ElCard class="data-card tabs-card">
      <ElTabs v-model="activeTab">
        <ElTabPane label="应收账款" name="receivable" lazy>
          <FinanceLedgerPanel kind="receivable" :can-write="canWrite" />
        </ElTabPane>
        <ElTabPane label="应付账款" name="payable" lazy>
          <FinanceLedgerPanel kind="payable" :can-write="canWrite" />
        </ElTabPane>
      </ElTabs>
    </ElCard>
  </section>
</template>
