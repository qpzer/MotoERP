<script setup lang="ts">
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ElMenu } from 'element-plus'
import MenuNode from './MenuNode.vue'
import type { MenuNode as MenuNodeType } from '../api/types'

const props = defineProps<{
  menus: MenuNodeType[]
}>()

const emit = defineEmits<{
  navigate: []
}>()

const route = useRoute()
const router = useRouter()

const activePath = computed(() => route.path)

const knownPaths = computed(() => {
  return new Set(
    router
      .getRoutes()
      .filter((record) => record.name !== 'not-found' && !record.path.includes(':'))
      .map((record) => record.path),
  )
})

function prune(nodes: MenuNodeType[]): MenuNodeType[] {
  return nodes.flatMap((node) => {
    const children = prune(node.children ?? [])
    if (node.type === 'DIRECTORY') {
      return children.length > 0 ? [{ ...node, children }] : []
    }
    return node.routePath && knownPaths.value.has(node.routePath)
      ? [{ ...node, children: [] }]
      : []
  })
}

const visibleMenus = computed(() => prune(props.menus))

function handleSelect(): void {
  emit('navigate')
}
</script>

<template>
  <ElMenu
    class="app-menu"
    :default-active="activePath"
    router
    @select="handleSelect"
  >
    <MenuNode v-for="node in visibleMenus" :key="node.code" :node="node" />
  </ElMenu>
</template>
