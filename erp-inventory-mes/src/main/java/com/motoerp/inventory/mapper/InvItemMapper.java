package com.motoerp.inventory.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.inventory.domain.InvItem;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;

public interface InvItemMapper extends BaseMapper<InvItem> {

    @Select("SELECT * FROM inv_item WHERE id = #{id} FOR UPDATE")
    InvItem selectForUpdate(@Param("id") Long id);
}
