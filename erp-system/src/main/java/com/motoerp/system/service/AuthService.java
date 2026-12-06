package com.motoerp.system.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.common.api.BusinessException;
import com.motoerp.system.api.AuthDtos.LoginRequest;
import com.motoerp.system.api.AuthDtos.LoginResponse;
import com.motoerp.system.api.AuthDtos.ProfileResponse;
import com.motoerp.system.domain.SysUser;
import com.motoerp.system.mapper.SysUserMapper;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;

@Service
public class AuthService {

    private final SysUserMapper userMapper;
    private final PasswordEncoder passwordEncoder;
    private final AccessPolicyService accessPolicy;
    private final JwtTokenService tokens;

    public AuthService(SysUserMapper userMapper, PasswordEncoder passwordEncoder,
                       AccessPolicyService accessPolicy, JwtTokenService tokens) {
        this.userMapper = userMapper;
        this.passwordEncoder = passwordEncoder;
        this.accessPolicy = accessPolicy;
        this.tokens = tokens;
    }

    public LoginResponse login(LoginRequest request) {
        SysUser user = userMapper.selectOne(Wrappers.<SysUser>lambdaQuery()
                .eq(SysUser::getUsername, request.username().trim()));
        if (user == null || !"ACTIVE".equals(user.getStatus())
                || !passwordEncoder.matches(request.password(), user.getPasswordHash())) {
            throw new BusinessException(HttpStatus.UNAUTHORIZED, "AUTH_INVALID_CREDENTIALS", "用户名或密码错误");
        }
        return tokens.issue(accessPolicy.profile(user));
    }

    public ProfileResponse me(long userId) {
        SysUser user = userMapper.selectById(userId);
        if (user == null || !"ACTIVE".equals(user.getStatus())) {
            throw new BusinessException(HttpStatus.UNAUTHORIZED, "AUTH_ACCOUNT_DISABLED", "账号不存在或已停用");
        }
        return accessPolicy.profile(user);
    }
}
