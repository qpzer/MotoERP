package com.motoerp.system.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.system.api.AuthDtos.LoginRequest;
import com.motoerp.system.api.AuthDtos.LoginResponse;
import com.motoerp.system.api.AuthDtos.ProfileResponse;
import com.motoerp.system.service.AuthService;
import com.motoerp.system.service.JwtTokenService;
import jakarta.validation.Valid;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/auth")
public class AuthController {

    private final AuthService auth;
    private final JwtTokenService tokens;
    private final ApiResponses responses;

    public AuthController(AuthService auth, JwtTokenService tokens, ApiResponses responses) {
        this.auth = auth;
        this.tokens = tokens;
        this.responses = responses;
    }

    @PostMapping("/login")
    public ResponseEntity<ApiResponse<LoginResponse>> login(@Valid @RequestBody LoginRequest request) {
        return responses.ok(auth.login(request));
    }

    @GetMapping("/me")
    public ResponseEntity<ApiResponse<ProfileResponse>> me(@AuthenticationPrincipal Jwt jwt) {
        return responses.ok(auth.me(Long.valueOf(jwt.getSubject())));
    }

    @PostMapping("/logout")
    public ResponseEntity<ApiResponse<Void>> logout(@AuthenticationPrincipal Jwt jwt) {
        try {
            tokens.revoke(jwt.getId(), jwt.getExpiresAt());
        } catch (DataAccessException ex) {
            throw new BusinessException(HttpStatus.SERVICE_UNAVAILABLE, "DEPENDENCY_UNAVAILABLE",
                    "注销状态暂时无法保存，请稍后重试");
        }
        return responses.ok(null);
    }
}
