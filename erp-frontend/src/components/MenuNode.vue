<script setup lang="ts">
import { ElMenuItem, ElSubMenu } from 'element-plus'
import type { MenuNode as MenuNodeType } from '../api/types'

defineOptions({ name: 'MenuNode' })

defineProps<{
  node: MenuNodeType
}>()
</script>

<template>
  <ElSubMenu v-if="node.type === 'DIRECTORY'" :index="`directory-${node.code}`">
    <template #title>{{ node.name }}</template>
    <MenuNode v-for="child in node.children" :key="child.code" :node="child" />
  </ElSubMenu>
  <ElMenuItem v-else :index="node.routePath ?? node.code">
    {{ node.name }}
  </ElMenuItem>
</template>
