package com.motoerp.inventory.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.inventory.domain.MesBom;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;

public interface MesBomMapper extends BaseMapper<MesBom> {

    @Select("SELECT * FROM mes_bom WHERE id = #{id} FOR UPDATE")
    MesBom selectForUpdate(@Param("id") Long id);
}
